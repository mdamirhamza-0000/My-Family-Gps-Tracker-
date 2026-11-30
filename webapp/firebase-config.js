// Firebase client config (public by design — asli security firestore.rules se aati hai).
// Ye values Android app wali hi hain (lib/firebase_options.dart).
//
// Agar web par Auth/Firestore "API key not valid" ya "blocked" error de:
//   Firebase Console > Project settings > Your apps > "Add app" > Web (</>)
//   aur wahan jo `firebaseConfig` mile, uski values yahan paste kar do.
//   (Android wali API key kabhi-kabhi sirf Android apps tak restricted hoti hai.)
export const firebaseConfig = {
  apiKey: "AIzaSyCVAJe1LRAF77fWIxwYDZBNw-4H2fTMDA0",
  authDomain: "gps-location-my-family.firebaseapp.com",
  projectId: "gps-location-my-family",
  storageBucket: "gps-location-my-family.firebasestorage.app",
  messagingSenderId: "473060406584",
  appId: "1:473060406584:android:431079d9e41c67075cbdcd",
};
