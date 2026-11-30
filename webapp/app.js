// Family GPS Tracker — web version.
// Android app (lib/main.dart) jaisa hi Firestore data model:
//   families/{code}/members/{memberId}  -> taaza location
//   families/{code}/numbers/{phone}     -> {memberId} pointer
import { initializeApp } from "https://www.gstatic.com/firebasejs/10.14.1/firebase-app.js";
import { getAuth, signInAnonymously } from "https://www.gstatic.com/firebasejs/10.14.1/firebase-auth.js";
import {
  getFirestore, doc, getDoc, setDoc, onSnapshot, serverTimestamp,
} from "https://www.gstatic.com/firebasejs/10.14.1/firebase-firestore.js";
import { firebaseConfig } from "./firebase-config.js";

const app = initializeApp(firebaseConfig);
const auth = getAuth(app);
const db = getFirestore(app);

// ---------------------------------------------------------------- consts ----
const OFFLINE_AFTER_MS = 3 * 60 * 1000; // itni der update na aaye to "purani"
const WRITE_EVERY_MS = 30 * 1000;       // Firestore me location kitni der baad likhni hai
const K = {
  code: "fgt_family_code",
  memberId: "fgt_member_id",
  numbers: "fgt_my_numbers",
  sharing: "fgt_sharing_on",
  history: "fgt_history",
  lastSearch: "fgt_last_search",
  seen: "fgt_seen_instructions",
};

// ---------------------------------------------------------------- helpers ---
const $ = (id) => document.getElementById(id);

function store(key, fallback = null) {
  try { const v = localStorage.getItem(key); return v === null ? fallback : v; }
  catch { return fallback; }
}
function setStore(key, value) {
  try { localStorage.setItem(key, value); } catch { /* private mode */ }
}
function delStore(key) {
  try { localStorage.removeItem(key); } catch { /* ignore */ }
}
function loadJson(key, fallback) {
  try { return JSON.parse(store(key, "")) ?? fallback; } catch { return fallback; }
}

/** Last 10 digits only: "+91 98765-43210" aur "9876543210" same maane jayen. */
function normalizePhone(input) {
  const digits = String(input).replace(/\D/g, "");
  return digits.length > 10 ? digits.slice(-10) : digits;
}

function ago(t) {
  const mins = Math.floor((Date.now() - t.getTime()) / 60000);
  if (mins < 1) return "abhi abhi";
  if (mins < 60) return `${mins} minute pehle`;
  const hrs = Math.floor(mins / 60);
  if (hrs < 24) return `${hrs} ghante pehle`;
  return `${Math.floor(hrs / 24)} din pehle`;
}

function clockTime(t) {
  const two = (n) => String(n).padStart(2, "0");
  const now = new Date();
  const h = t.getHours() % 12 === 0 ? 12 : t.getHours() % 12;
  const ap = t.getHours() >= 12 ? "PM" : "AM";
  const today = t.toDateString() === now.toDateString();
  return `${today ? "" : `${two(t.getDate())}/${two(t.getMonth() + 1)} `}${h}:${two(t.getMinutes())} ${ap}`;
}

const mapsLink = (lat, lng) =>
  `https://www.google.com/maps/search/?api=1&query=${lat},${lng}`;

function show(el, on) { el.hidden = !on; }

// ------------------------------------------------------------ Firestore -----
const familyCode = () => store(K.code, "");
const memberDoc = (id) => doc(db, "families", familyCode(), "members", id);
const numberDoc = (phone) => doc(db, "families", familyCode(), "numbers", phone);

let authReady = null;
function ensureAuth() {
  if (!authReady) {
    authReady = (async () => {
      if (auth.currentUser) return;
      await signInAnonymously(auth);
    })().catch((e) => { authReady = null; throw e; });
  }
  return authReady;
}

/**
 * Apna memberId: pehle se phone/browser me ho to wahi; nahi to agar kisi number
 * ka pointer pehle se registry me hai (jaise Android app se) to wahi memberId
 * apnao, taaki wahi location doc use ho aur pointer na tute; warna naya banao.
 */
async function resolveOwnMemberId(numbers) {
  let id = store(K.memberId);
  if (!id) {
    for (const n of numbers) {
      try {
        const s = await getDoc(numberDoc(n));
        const m = s.data()?.memberId;
        if (m) { id = m; break; }
      } catch { /* agle number se try karo */ }
    }
  }
  if (!id) id = `${Date.now()}-${Math.floor(Math.random() * 999999)}`;
  setStore(K.memberId, id);
  return id;
}

/** Purana pointer kabhi nahi mitaya jaata — purana number hamesha fetch hota rahega. */
async function linkNumbers(numbers, memberId) {
  for (const n of numbers) {
    try { await setDoc(numberDoc(n), { memberId }, { merge: true }); } catch { /* ignore */ }
  }
}

const myNumbers = () => loadJson(K.numbers, []);

/** Number -> {ref, data}. Pehle numbers/<phone> pointer, phir purana members/<phone>. */
async function resolveMember(phone) {
  try {
    const link = await getDoc(numberDoc(phone));
    const memberId = link.data()?.memberId;
    if (memberId) {
      const ref = memberDoc(memberId);
      const snap = await getDoc(ref);
      if (snap.exists()) return { ref, data: snap.data() };
    }
  } catch { /* legacy try karo */ }
  try {
    const ref = memberDoc(phone);
    const snap = await getDoc(ref);
    if (snap.exists()) return { ref, data: snap.data() };
  } catch { /* ignore */ }
  return null;
}

// ------------------------------------------------------- SHARING (GPS) -----
let watchId = null;
let wakeLock = null;
let lastWrite = 0;

async function setStatus(status) {
  try {
    const id = store(K.memberId);
    if (!id) return;
    await setDoc(memberDoc(id), { status, statusAt: serverTimestamp() }, { merge: true });
  } catch { /* ignore */ }
}

async function acquireWakeLock() {
  try {
    if ("wakeLock" in navigator && !wakeLock) {
      wakeLock = await navigator.wakeLock.request("screen");
      wakeLock.addEventListener("release", () => { wakeLock = null; });
    }
  } catch { /* browser allow nahi karta */ }
}
function releaseWakeLock() {
  try { wakeLock?.release(); } catch { /* ignore */ }
  wakeLock = null;
}
document.addEventListener("visibilitychange", () => {
  if (document.visibilityState === "visible" && watchId !== null) acquireWakeLock();
});

function setShareUi(on, msg = "") {
  $("shareToggle").checked = on;
  $("shareState").textContent = on ? "ON: family dekh sakti hai" : "OFF";
  $("shareMsg").textContent = msg;
}

async function onPosition(pos) {
  const now = Date.now();
  if (now - lastWrite < WRITE_EVERY_MS) return;
  lastWrite = now;
  try {
    await ensureAuth();
    await setDoc(memberDoc(store(K.memberId)), {
      lat: pos.coords.latitude,
      lng: pos.coords.longitude,
      accuracy: pos.coords.accuracy,
      updatedAt: serverTimestamp(),
      status: "ok",
      statusAt: serverTimestamp(),
    }, { merge: true });
    setShareUi(true, `Aakhri baar bheji: ${clockTime(new Date())}. Page khula rakho.`);
  } catch {
    lastWrite = 0; // agli fix par dobara try karo
    setShareUi(true, "Internet / Firebase se connect nahi ho paa raha. Dobara try karenge.");
  }
}

function onPositionError(err) {
  if (err.code === err.PERMISSION_DENIED) {
    stopSharing(false);
    setShareUi(false, "Location permission band hai. Browser/site settings me Location ko Allow karo.");
  } else {
    setShareUi(true, "GPS abhi nahi mil raha (Location ON hai?). Mil-te hi sharing chalu hogi.");
    setStatus("location_off");
  }
}

async function startSharing() {
  if (!("geolocation" in navigator)) {
    setShareUi(false, "Ye browser location support nahi karta.");
    return false;
  }
  if (!window.isSecureContext) {
    setShareUi(false, "Location ke liye page HTTPS par khulna chahiye.");
    return false;
  }
  const numbers = myNumbers();
  if (!numbers.length) {
    setShareUi(false, "Pehle menu se apna number daalo.");
    return false;
  }
  try {
    await ensureAuth();
    const id = await resolveOwnMemberId(numbers);
    await linkNumbers(numbers, id);
  } catch {
    setShareUi(false, "Firebase se connect nahi ho paya. Internet check karo.");
    return false;
  }
  if (watchId !== null) navigator.geolocation.clearWatch(watchId);
  lastWrite = 0;
  watchId = navigator.geolocation.watchPosition(onPosition, onPositionError, {
    enableHighAccuracy: true, maximumAge: 10000, timeout: 30000,
  });
  setStore(K.sharing, "1");
  setShareUi(true, "GPS dhundh rahe hain… page khula rakho.");
  acquireWakeLock();
  return true;
}

function stopSharing(markOff = true) {
  if (watchId !== null) navigator.geolocation.clearWatch(watchId);
  watchId = null;
  releaseWakeLock();
  setStore(K.sharing, "0");
  if (markOff) setStatus("off");
}

// -------------------------------------------------------------- FETCH -------
let unsubscribe = null;
let map = null;
let marker = null;

function showOnMap(lat, lng) {
  show($("result"), true);
  if (!map) {
    map = L.map("map").setView([lat, lng], 16);
    L.tileLayer("https://tile.openstreetmap.org/{z}/{x}/{y}.png", {
      maxZoom: 19,
      attribution: '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a>',
    }).addTo(map);
    marker = L.marker([lat, lng]).addTo(map);
  } else {
    marker.setLatLng([lat, lng]);
    map.setView([lat, lng], Math.max(map.getZoom(), 16));
  }
  setTimeout(() => map.invalidateSize(), 50);
  $("gmapsLink").href = mapsLink(lat, lng);
}

function describe(data, isMine) {
  const lines = [];
  const updated = data.updatedAt?.toDate?.();
  const since = data.statusAt?.toDate?.();
  if (data.status === "location_off") {
    lines.push(`Unka Location band hai${since ? ` (${ago(since)} se)` : ""}.`);
  }
  if (updated) {
    lines.push(`Ye aakhri location hai: ${ago(updated)} (${clockTime(updated)}).`);
    if (!isMine && Date.now() - updated.getTime() > OFFLINE_AFTER_MS && data.status !== "location_off") {
      lines.push("Location purani hai: unka internet ya page band ho sakta hai. Jaise hi wo wapas online aayenge, map apne aap update hoga.");
    }
  }
  return lines.join("\n");
}

function renderMember(data, isMine) {
  if (typeof data.lat !== "number" || typeof data.lng !== "number") {
    $("findErr").textContent = "Is number ki location abhi nahi mili.";
    show($("result"), false);
    return;
  }
  $("findErr").textContent = "";
  $("resultMeta").textContent = describe(data, isMine);
  showOnMap(data.lat, data.lng);
}

async function fetchLocation(phone, name) {
  $("findErr").textContent = "";
  $("findInfo").textContent = "";
  if (unsubscribe) { unsubscribe(); unsubscribe = null; }
  $("findBtn").disabled = true;
  try {
    await ensureAuth();
    const found = await resolveMember(phone);
    if (!found || typeof found.data.lat !== "number") {
      show($("result"), false);
      $("findErr").textContent = "Is number ki location abhi nahi mili.";
      return;
    }
    const isMine = myNumbers().includes(phone);
    setStore(K.lastSearch, phone);
    addHistory(phone, name);
    renderMember(found.data, isMine);
    // Live updates: member nayi location likhe to map khud badle.
    unsubscribe = onSnapshot(found.ref, (snap) => {
      if (snap.exists()) renderMember(snap.data(), isMine);
    }, () => { /* network error: purani location dikhti rahe */ });
  } catch {
    $("findErr").textContent = "Internet check karo aur dobara try karo.";
  } finally {
    $("findBtn").disabled = false;
  }
}

// ------------------------------------------------------------ HISTORY -------
let history = [];

function saveHistory() { setStore(K.history, JSON.stringify(history)); }

function addHistory(phone, name) {
  let keepName = name;
  if (!keepName) keepName = history.find((e) => e.phone === phone)?.name ?? "";
  history = history.filter((e) => e.phone !== phone);
  history.unshift({ phone, name: keepName, t: Date.now() });
  history = history.slice(0, 20);
  saveHistory();
  renderHistory();
}

function renderHistory() {
  const ul = $("history");
  ul.replaceChildren();
  show($("historyBox"), history.length > 0);
  for (const e of history) {
    const li = document.createElement("li");

    const who = document.createElement("div");
    who.className = "who";
    const b = document.createElement("b");
    b.textContent = e.name || e.phone;
    const s = document.createElement("small");
    s.textContent = `${e.name ? `${e.phone} • ` : ""}${ago(new Date(e.t))}`;
    who.append(b, s);
    who.addEventListener("click", () => {
      $("findName").value = e.name;
      $("findPhone").value = e.phone;
      fetchLocation(e.phone, e.name);
    });

    const edit = document.createElement("button");
    edit.type = "button";
    edit.textContent = "✎";
    edit.title = "Edit karo";
    edit.addEventListener("click", () => openEditHistory(e));

    const del = document.createElement("button");
    del.type = "button";
    del.textContent = "✕";
    del.title = "History se hatao";
    del.addEventListener("click", () => {
      history = history.filter((x) => x.phone !== e.phone);
      saveHistory();
      renderHistory();
    });

    li.append(who, edit, del);
    ul.append(li);
  }
}

let editingPhone = null;
function openEditHistory(e) {
  editingPhone = e.phone;
  $("ehName").value = e.name;
  $("ehPhone").value = e.phone;
  $("editHistory").showModal();
}

// ------------------------------------------------------------- SCREENS ------
function showScreen(name) {
  show($("setup"), name === "setup");
  show($("main"), name === "main");
  show($("menuBtn"), name === "main");
}

function validNumbers(n1raw, n2raw) {
  const n1 = normalizePhone(n1raw);
  const n2 = normalizePhone(n2raw);
  if (n1.length !== 10) return { error: "Pehla number 10 digit ka hona chahiye." };
  if (n2raw.trim() && n2.length !== 10) {
    return { error: "Dusra number 10 digit ka hona chahiye (ya khali chhodo)." };
  }
  return { numbers: n2.length === 10 ? [n1, n2] : [n1] };
}

async function saveMyNumbers(numbers) {
  setStore(K.numbers, JSON.stringify(numbers));
  await ensureAuth();
  const id = await resolveOwnMemberId(numbers);
  await linkNumbers(numbers, id);
}

function enterMain() {
  showScreen("main");
  history = loadJson(K.history, []);
  renderHistory();
  $("findPhone").value = store(K.lastSearch, "");
  setShareUi(false);
  if (store(K.sharing) === "1") startSharing();
  if (store(K.seen) !== "1") $("instructions").showModal();
}

// ---------------------------------------------------------------- events ----
$("setupForm").addEventListener("submit", async (ev) => {
  ev.preventDefault();
  $("setupErr").textContent = "";
  const code = $("setupCode").value.trim();
  if (code.length < 6 || code.includes("/")) {
    $("setupErr").textContent = "Family code kam se kam 6 akshar ka ho aur usme '/' na ho.";
    return;
  }
  const v = validNumbers($("setupN1").value, $("setupN2").value);
  if (v.error) { $("setupErr").textContent = v.error; return; }
  const btn = ev.submitter ?? ev.target.querySelector("button[type=submit]");
  btn.disabled = true;
  try {
    setStore(K.code, code);
    await saveMyNumbers(v.numbers);
    $("setupCode").value = "";
    enterMain();
  } catch (e) {
    delStore(K.code);
    $("setupErr").textContent =
      `Kuch gadbad hui: ${e?.code || e?.message || e}\nInternet check karo; ya firebase-config.js me Web app config daalo.`;
  } finally {
    btn.disabled = false;
  }
});

$("shareToggle").addEventListener("change", async (ev) => {
  if (ev.target.checked) {
    const ok = await startSharing();
    if (!ok) ev.target.checked = false;
  } else {
    stopSharing();
    setShareUi(false);
  }
});

$("findForm").addEventListener("submit", (ev) => {
  ev.preventDefault();
  const phone = normalizePhone($("findPhone").value);
  if (phone.length !== 10) {
    $("findErr").textContent = "10 digit ka mobile number daalo.";
    return;
  }
  fetchLocation(phone, $("findName").value.trim());
});

$("menuBtn").addEventListener("click", () => $("menu").showModal());

$("editNumbersBtn").addEventListener("click", () => {
  $("menu").close();
  const cur = myNumbers();
  $("editN1").value = cur[0] ?? "";
  $("editN2").value = cur[1] ?? "";
  $("editErr").textContent = "";
  $("editNumbers").showModal();
});
$("editCancel").addEventListener("click", () => $("editNumbers").close());
$("editNumbersForm").addEventListener("submit", async (ev) => {
  ev.preventDefault();
  const v = validNumbers($("editN1").value, $("editN2").value);
  if (v.error) { $("editErr").textContent = v.error; return; }
  try {
    await saveMyNumbers(v.numbers);
    $("editNumbers").close();
    $("shareMsg").textContent = "Number save ho gaya.";
  } catch {
    $("editErr").textContent = "Save nahi hua. Internet check karo.";
  }
});

$("editHistoryForm").addEventListener("submit", (ev) => {
  ev.preventDefault();
  const newPhone = normalizePhone($("ehPhone").value);
  if (newPhone.length !== 10) return;
  history = history.filter((x) => x.phone !== editingPhone && x.phone !== newPhone);
  history.unshift({ phone: newPhone, name: $("ehName").value.trim(), t: Date.now() });
  history = history.slice(0, 20);
  saveHistory();
  renderHistory();
  $("editHistory").close();
});
$("ehCancel").addEventListener("click", () => $("editHistory").close());

$("helpBtn").addEventListener("click", () => { $("menu").close(); $("instructions").showModal(); });
$("instructionsOk").addEventListener("click", () => {
  setStore(K.seen, "1");
  $("instructions").close();
});

$("resetBtn").addEventListener("click", () => {
  if (!confirm("Family code aur is browser ka saved data hata dein? Sharing band ho jayegi.")) return;
  stopSharing();
  if (unsubscribe) { unsubscribe(); unsubscribe = null; }
  [K.code, K.memberId, K.numbers, K.sharing, K.history, K.lastSearch].forEach(delStore);
  $("menu").close();
  show($("result"), false);
  showScreen("setup");
});

// ------------------------------------------------------------ PWA install ----
if ("serviceWorker" in navigator && window.isSecureContext) {
  navigator.serviceWorker.register("sw.js").catch(() => { /* install optional */ });
}

let installPrompt = null;
window.addEventListener("beforeinstallprompt", (ev) => {
  ev.preventDefault();
  installPrompt = ev;
  show($("installBtn"), true);
});
$("installBtn").addEventListener("click", async () => {
  if (!installPrompt) return;
  installPrompt.prompt();
  try { await installPrompt.userChoice; } catch { /* ignore */ }
  installPrompt = null;
  show($("installBtn"), false);
});
window.addEventListener("appinstalled", () => show($("installBtn"), false));

// ----------------------------------------------------------------- boot -----
if (familyCode() && myNumbers().length) {
  enterMain();
} else {
  showScreen("setup");
}
