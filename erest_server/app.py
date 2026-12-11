"""EREST server.

1) Link se video download (yt-dlp): YouTube, Instagram, Facebook, Snapchat.
2) Remix (ffmpeg): ek video ki awaaz + ready effects, aapki apni video par.

Lambe kaam "jobs" ki tarah chalte hain: app job banata hai, phir status poll karta hai,
aur taiyaar hone par file download karta hai (free hosts ke request timeout se bachne ke liye).
Har request par X-API-Key chahiye (env EREST_API_KEY).
"""
from __future__ import annotations

import os
import re
import secrets
import shutil
import tempfile
import threading
import time
import uuid
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from urllib.parse import urlparse

from fastapi import Depends, FastAPI, File, Form, Header, HTTPException, UploadFile
from fastapi.responses import FileResponse
from pydantic import BaseModel

import remix

API_KEY = os.environ.get("EREST_API_KEY", "")
if not API_KEY:
    raise RuntimeError("EREST_API_KEY environment variable set karo (koi bhi lamba random text).")

MAX_UPLOAD_MB = int(os.environ.get("EREST_MAX_UPLOAD_MB", "200"))
MAX_DOWNLOAD_MB = int(os.environ.get("EREST_MAX_DOWNLOAD_MB", "300"))
MAX_DURATION_S = int(os.environ.get("EREST_MAX_DURATION_S", "900"))
JOB_TTL_S = int(os.environ.get("EREST_JOB_TTL_S", "1800"))
WORKERS = int(os.environ.get("EREST_WORKERS", "2"))
# Optional: Netscape cookies.txt ka poora text (login-wale Instagram/Facebook ya YouTube bot-check ke liye).
COOKIES_TEXT = os.environ.get("EREST_COOKIES", "")

# SSRF se bachne ke liye: server sirf in sites ke link kholega.
ALLOWED_HOSTS = ("youtube.com", "youtu.be", "instagram.com", "facebook.com", "fb.watch", "snapchat.com")

ROOT = Path(tempfile.mkdtemp(prefix="erest_"))
COOKIE_FILE: Path | None = None
if COOKIES_TEXT.strip():
    COOKIE_FILE = ROOT / "cookies.txt"
    COOKIE_FILE.write_text(COOKIES_TEXT)

JOBS: dict[str, dict] = {}
LOCK = threading.Lock()
POOL = ThreadPoolExecutor(max_workers=WORKERS)

app = FastAPI(title="EREST server")


# ----------------------------------------------------------------- helpers ----
def require_key(x_api_key: str = Header(default="")) -> None:
    if not secrets.compare_digest(x_api_key.encode(), API_KEY.encode()):
        raise HTTPException(401, "API key galat hai.")


def check_url(raw: str) -> str:
    url = raw.strip()
    u = urlparse(url)
    host = (u.hostname or "").lower()
    ok = any(host == h or host.endswith("." + h) for h in ALLOWED_HOSTS)
    if u.scheme not in ("http", "https") or not ok:
        raise HTTPException(400, "Sirf YouTube, Instagram, Facebook aur Snapchat ke link chalenge.")
    return url


def new_job(kind: str) -> tuple[str, Path]:
    jid = uuid.uuid4().hex
    d = ROOT / jid
    d.mkdir()
    with LOCK:
        JOBS[jid] = {
            "id": jid, "kind": kind, "status": "running", "progress": None,
            "message": "Shuru ho raha hai…", "error": None,
            "path": None, "filename": None, "created": time.time(),
        }
    return jid, d


def update(jid: str, **kw) -> None:
    with LOCK:
        if jid in JOBS:
            JOBS[jid].update(kw)


def public(job: dict) -> dict:
    return {k: job[k] for k in ("id", "kind", "status", "progress", "message", "error", "filename")}


def safe_name(title: str | None, fallback: str) -> str:
    t = re.sub(r"[^\w\- ]+", "", title or "", flags=re.UNICODE).strip()[:60]
    return t or fallback


def save_upload(up: UploadFile, dest: Path) -> None:
    limit = MAX_UPLOAD_MB * 1024 * 1024
    size = 0
    with dest.open("wb") as f:
        while True:
            chunk = up.file.read(1024 * 1024)
            if not chunk:
                break
            size += len(chunk)
            if size > limit:
                raise HTTPException(413, f"File {MAX_UPLOAD_MB} MB se badi hai.")
            f.write(chunk)
    if size == 0:
        raise HTTPException(400, "File khali hai.")


ANSI = re.compile(r"\x1b\[[0-9;]*m")


def friendly_download_error(msg: str) -> str:
    m = ANSI.sub("", msg)
    low = m.lower()
    if "sign in" in low or "login" in low or "cookies" in low or "bot" in low:
        return ("Is video ke liye login / bot-check chahiye (YouTube aur Instagram aksar server IP block karte hain). "
                "Server par EREST_COOKIES set karne se ye theek ho sakta hai.")
    if "private" in low:
        return "Ye video private hai."
    if "unsupported url" in low or "no suitable extractor" in low:
        return "Is link se video nahi mila (shayad post me video hi nahi hai)."
    if "does not pass filter" in low or "duration" in low:
        return f"Video {MAX_DURATION_S // 60} minute se lambi hai."
    if "larger than max-filesize" in low or "max-filesize" in low:
        return f"Video {MAX_DOWNLOAD_MB} MB se badi hai."
    return "Download nahi ho paya: " + m.replace("ERROR:", "").strip()[:200]


# ------------------------------------------------------------------ workers ---
def _download_worker(jid: str, job_dir: Path, url: str) -> None:
    try:
        import yt_dlp
        from yt_dlp.utils import match_filter_func

        def hook(d: dict) -> None:
            if d.get("status") == "downloading":
                total = d.get("total_bytes") or d.get("total_bytes_estimate") or 0
                if total:
                    update(jid, progress=min(0.98, d.get("downloaded_bytes", 0) / total),
                           message="Download ho raha hai…")
            elif d.get("status") == "finished":
                update(jid, progress=0.99, message="Video taiyaar ho rahi hai…")

        opts = {
            "outtmpl": str(job_dir / "%(id)s.%(ext)s"),
            "format": "bv*[height<=1080][ext=mp4]+ba[ext=m4a]/b[ext=mp4]/bv*[height<=1080]+ba/b",
            "merge_output_format": "mp4",
            "noplaylist": True,
            "quiet": True,
            "no_warnings": True,
            "max_filesize": MAX_DOWNLOAD_MB * 1024 * 1024,
            "match_filter": match_filter_func(f"duration <=? {MAX_DURATION_S}"),
            # Sirf ye sites (generic extractor band => koi bhi URL fetch nahi hoga).
            "allowed_extractors": ["(?i)youtube.*", "(?i)instagram.*", "(?i)facebook.*", "(?i)snapchat.*"],
            "progress_hooks": [hook],
            "socket_timeout": 30,
            "retries": 3,
        }
        if COOKIE_FILE:
            opts["cookiefile"] = str(COOKIE_FILE)
        with yt_dlp.YoutubeDL(opts) as ydl:
            info = ydl.extract_info(url, download=True)

        files = [p for p in job_dir.iterdir() if p.is_file() and p.suffix.lower() in (".mp4", ".mkv", ".webm", ".mov")]
        if not files:
            raise RuntimeError("Download ke baad video file nahi mili.")
        best = max(files, key=lambda p: p.stat().st_size)
        title = (info or {}).get("title") if isinstance(info, dict) else None
        update(jid, status="done", progress=1.0, message="Taiyaar!", path=str(best),
               filename=f"{safe_name(title, 'video')}{best.suffix.lower()}")
    except Exception as e:  # noqa: BLE001
        update(jid, status="error", error=friendly_download_error(str(e)), message="Fail")


def _remix_worker(jid: str, job_dir: Path, own: Path, sound: Path, effects: list[str],
                  keep: bool, vol: float) -> None:
    try:
        out = job_dir / "remix.mp4"
        update(jid, message="Effects aur awaaz laga rahe hain… (thoda time lagega)")
        remix.run_remix(own, sound, out, effects, keep, vol)
        update(jid, status="done", progress=1.0, message="Taiyaar!", path=str(out),
               filename="EREST_remix.mp4")
    except remix.RemixError as e:
        update(jid, status="error", error=str(e), message="Fail")
    except Exception as e:  # noqa: BLE001
        update(jid, status="error", error="Video banane me gadbad hui: " + str(e)[:200], message="Fail")


def _janitor() -> None:
    while True:
        time.sleep(60)
        now = time.time()
        with LOCK:
            old = [j for j, v in JOBS.items() if now - v["created"] > JOB_TTL_S]
            for j in old:
                JOBS.pop(j, None)
        for j in old:
            shutil.rmtree(ROOT / j, ignore_errors=True)


threading.Thread(target=_janitor, daemon=True).start()


# ---------------------------------------------------------------- endpoints ---
class DownloadReq(BaseModel):
    url: str


@app.get("/")
def index() -> dict:
    return {"name": "EREST server", "ok": True}


@app.get("/health")
def health() -> dict:
    try:
        import yt_dlp
        ver = yt_dlp.version.__version__
    except Exception:  # noqa: BLE001
        ver = "?"
    return {"ok": True, "yt_dlp": ver, "ffmpeg": shutil.which("ffmpeg") is not None,
            "cookies": COOKIE_FILE is not None}


@app.post("/api/download", dependencies=[Depends(require_key)])
def start_download(req: DownloadReq) -> dict:
    url = check_url(req.url)
    jid, d = new_job("download")
    POOL.submit(_download_worker, jid, d, url)
    return {"job_id": jid}


@app.post("/api/remix", dependencies=[Depends(require_key)])
def start_remix(
    own_video: UploadFile = File(...),
    sound_video: UploadFile | None = File(default=None),
    sound_job: str = Form(default=""),
    effects: str = Form(default=""),
    keep_original_audio: bool = Form(default=False),
    original_volume: float = Form(default=0.3),
) -> dict:
    try:
        eff = remix.parse_effects(effects)
    except remix.RemixError as e:
        raise HTTPException(400, str(e)) from e
    if bool(sound_video and sound_video.filename) == bool(sound_job):
        raise HTTPException(400, "Awaaz ka source ek hi do: ya to video file, ya pehle download kiya hua video.")

    jid, d = new_job("remix")
    try:
        own = d / "own.mp4"
        save_upload(own_video, own)
        if sound_job:
            with LOCK:
                src = JOBS.get(sound_job)
                src_path = Path(src["path"]) if src and src["status"] == "done" and src["path"] else None
            if not src_path or not src_path.exists():
                raise HTTPException(400, "Download kiya hua video ab server par nahi hai (30 min baad hat jata hai). Dobara download karo.")
            sound = d / ("sound" + src_path.suffix)
            shutil.copyfile(src_path, sound)
        else:
            sound = d / "sound.mp4"
            save_upload(sound_video, sound)  # type: ignore[arg-type]
    except HTTPException:
        with LOCK:
            JOBS.pop(jid, None)
        shutil.rmtree(d, ignore_errors=True)
        raise
    POOL.submit(_remix_worker, jid, d, own, sound, eff, keep_original_audio, original_volume)
    return {"job_id": jid}


@app.get("/api/jobs/{jid}", dependencies=[Depends(require_key)])
def job_status(jid: str) -> dict:
    with LOCK:
        job = JOBS.get(jid)
        if not job:
            raise HTTPException(404, "Job nahi mila (shayad purana ho gaya).")
        return public(job)


@app.get("/api/jobs/{jid}/file", dependencies=[Depends(require_key)])
def job_file(jid: str) -> FileResponse:
    with LOCK:
        job = JOBS.get(jid)
        path = Path(job["path"]) if job and job["status"] == "done" and job["path"] else None
        name = job["filename"] if job else None
    if not path or not path.exists():
        raise HTTPException(404, "File taiyaar nahi hai.")
    return FileResponse(path, media_type="video/mp4", filename=name or "video.mp4")
