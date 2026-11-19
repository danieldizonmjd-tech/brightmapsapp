import { state, el } from "./state.js";
import { apiFetch, apiUrl, setToken, restoreSessionFromStorage } from "./api.js";
import { safeJson } from "./lib.js";
import { toast, updateAccountLabel } from "./ui.js";

const FIREBASE_AUTH_MESSAGES = {
  EMAIL_EXISTS: "An account already exists for this email.",
  EMAIL_NOT_FOUND: "Incorrect email or password.",
  INVALID_PASSWORD: "Incorrect email or password.",
  INVALID_LOGIN_CREDENTIALS: "Incorrect email or password.",
  USER_DISABLED: "This account has been disabled.",
  INVALID_EMAIL: "Enter a valid email address.",
  MISSING_PASSWORD: "Enter your password.",
  WEAK_PASSWORD: "Password must be at least 10 characters with upper, lower, and a number.",
  OPERATION_NOT_ALLOWED: "Email/password sign-in is not enabled for this Firebase project.",
  CONFIGURATION_NOT_FOUND: "Firebase Authentication is not fully configured for this project yet.",
  TOO_MANY_ATTEMPTS_TRY_LATER: "Too many attempts. Try again later.",
  "auth/email-already-in-use": "An account already exists for this email.",
  "auth/invalid-email": "Enter a valid email address.",
  "auth/invalid-credential": "Incorrect email or password.",
  "auth/user-not-found": "Incorrect email or password.",
  "auth/wrong-password": "Incorrect email or password.",
  "auth/configuration-not-found": "Firebase Authentication is not fully configured for this project yet.",
  "auth/too-many-requests": "Too many attempts. Try again later.",
  "auth/network-request-failed": "Network error. Check your connection and try again.",
  "auth/popup-closed-by-user": "The sign-in window was closed before finishing.",
  "auth/unauthorized-domain": "This domain is not approved in Firebase Authentication.",
  "auth/operation-not-allowed": "That sign-in method is not enabled in Firebase Authentication yet.",
  "auth/account-exists-with-different-credential": "An account already exists with a different sign-in method. Use that method first.",
};

const PASSWORD_RULES = [
  { key: "length", test: (value) => value.length >= 10 },
  { key: "lower", test: (value) => /[a-z]/.test(value) },
  { key: "upper", test: (value) => /[A-Z]/.test(value) },
  { key: "number", test: (value) => /\d/.test(value) },
];

const PROVIDER_CONFIG = {
  google: {
    label: "Google",
    build(firebase) {
      const provider = new firebase.GoogleAuthProvider();
      provider.setCustomParameters({ prompt: "select_account" });
      return provider;
    },
  },
  microsoft: {
    label: "Microsoft",
    build(firebase) {
      const provider = new firebase.OAuthProvider("microsoft.com");
      provider.setCustomParameters({ prompt: "select_account" });
      provider.addScope("email");
      provider.addScope("profile");
      return provider;
    },
  },
  apple: {
    label: "Apple",
    build(firebase) {
      const provider = new firebase.OAuthProvider("apple.com");
      provider.addScope("email");
      provider.addScope("name");
      return provider;
    },
  },
};

let firebaseClientPromise = null;

function getFirebaseConfig() {
  return state.config?.firebase || null;
}

function firebaseAuthEnabled() {
  const config = getFirebaseConfig();
  return Boolean(config?.enabled && config?.apiKey);
}

function hasRealSession() {
  return Boolean(state.token && state.token !== "dev-bypass" && state.token !== "guest-bypass");
}

function isRegisterMode() {
  return Boolean(el.tabRegister?.classList.contains("is-active"));
}

function setAuthStatus(message = "", tone = "") {
  if (!el.authStatus) return;
  el.authStatus.textContent = message;
  if (tone) el.authStatus.dataset.tone = tone;
  else delete el.authStatus.dataset.tone;
}

function syncAuthControls() {
  if (el.authLogout) el.authLogout.hidden = !hasRealSession();
  if (el.authGuest) el.authGuest.hidden = hasRealSession();
}

function updatePasswordRules() {
  const password = el.authPass?.value || "";
  const active = isRegisterMode() && password.length > 0;
  document.querySelectorAll("[data-password-rule]").forEach((node) => {
    const rule = PASSWORD_RULES.find((entry) => entry.key === node.dataset.passwordRule);
    node.classList.toggle("is-met", Boolean(active && rule?.test(password)));
  });
}

function updateProviderLabels() {
  const verb = isRegisterMode() ? "Create with" : "Continue with";
  document.querySelectorAll("[data-auth-provider]").forEach((button) => {
    const providerKey = button.dataset.authProvider;
    const label = PROVIDER_CONFIG[providerKey]?.label;
    const textNode = button.querySelector("[data-provider-label]");
    if (label && textNode) textNode.textContent = `${verb} ${label}`;
  });
}

function setAuthMode(mode) {
  const isRegister = mode === "register";
  el.tabLogin?.classList.toggle("is-active", !isRegister);
  el.tabRegister?.classList.toggle("is-active", isRegister);
  if (el.authCard) el.authCard.dataset.mode = mode;
  if (el.authTitle) {
    el.authTitle.textContent = isRegister ? "Create your account" : "Welcome back";
  }
  if (el.authSub) {
    el.authSub.textContent = isRegister
      ? "Save your favorite routes, commute routines, and BrightMaps preferences across devices."
      : "Sign in to sync saved places, commute memory, and your preferred BrightMaps defaults.";
  }
  if (el.authSubmitLabel) {
    el.authSubmitLabel.textContent = isRegister ? "Create with email" : "Sign in with email";
  }
  if (el.authGuest) {
    el.authGuest.textContent = isRegister ? "Try it as guest first" : "Continue as guest";
  }
  if (el.authPass) {
    el.authPass.autocomplete = isRegister ? "new-password" : "current-password";
  }
  if (el.authConfirmWrap) {
    el.authConfirmWrap.hidden = !isRegister;
  }
  if (el.authPasswordPanel) {
    el.authPasswordPanel.hidden = !isRegister;
  }
  updateProviderLabels();
  updatePasswordRules();
  setAuthStatus("");
}

function validatePassword(password) {
  const failures = PASSWORD_RULES.filter((rule) => !rule.test(password));
  if (!failures.length) return "";
  if (failures.some((rule) => rule.key === "length")) return "Use at least 10 characters.";
  if (failures.some((rule) => rule.key === "lower")) return "Add a lowercase letter to your password.";
  if (failures.some((rule) => rule.key === "upper")) return "Add an uppercase letter to your password.";
  return "Add at least one number to your password.";
}

function validateEmail(email) {
  return /\S+@\S+\.\S+/.test(email);
}

function mapFirebaseError(error, providerKey = "") {
  const providerLabel = PROVIDER_CONFIG[providerKey]?.label || "That provider";
  const rawCode = rawFirebaseCode(error);

  if (rawCode === "auth/operation-not-supported-in-this-environment") {
    return `${providerLabel} sign-in is not supported in this browser context.`;
  }
  if (rawCode === "auth/operation-not-allowed") {
    return `${providerLabel} sign-in is not enabled in Firebase Authentication yet.`;
  }
  if (rawCode === "auth/unauthorized-domain") {
    return "This domain is not approved in Firebase Authentication.";
  }
  if (rawCode === "auth/account-exists-with-different-credential") {
    return "An account already exists with a different sign-in method. Use that method first.";
  }
  if (rawCode === "auth/popup-blocked") {
    return `Popup blocked. Retrying ${providerLabel} in the browser…`;
  }
  if (FIREBASE_AUTH_MESSAGES[rawCode]) {
    return FIREBASE_AUTH_MESSAGES[rawCode];
  }
  return error?.message || "Sign in failed.";
}

function rawFirebaseCode(error) {
  return String(error?.code || error?.error?.message || error?.message || "").split(" : ")[0].trim();
}

async function getFirebaseClient() {
  if (!firebaseAuthEnabled()) {
    throw new Error("Secure sign-in is not enabled right now.");
  }
  if (!firebaseClientPromise) {
    firebaseClientPromise = Promise.all([
      import("https://www.gstatic.com/firebasejs/10.14.1/firebase-app.js"),
      import("https://www.gstatic.com/firebasejs/10.14.1/firebase-auth.js"),
    ])
      .then(([appModule, authModule]) => {
        const config = getFirebaseConfig();
        const app = appModule.getApps().length
          ? appModule.getApp()
          : appModule.initializeApp({
              apiKey: config.apiKey,
              authDomain: config.authDomain,
              projectId: config.projectId,
              appId: config.appId,
              storageBucket: config.storageBucket,
              messagingSenderId: config.messagingSenderId,
              measurementId: config.measurementId,
            });
        const auth = authModule.getAuth(app);
        auth.languageCode = navigator.language || "en";
        authModule.useDeviceLanguage?.(auth);
        return { auth, ...authModule };
      })
      .catch((error) => {
        firebaseClientPromise = null;
        console.warn("Failed to load Firebase web auth modules.", error);
        throw new Error("Secure sign-in modules could not be loaded.");
      });
  }
  return firebaseClientPromise;
}

async function exchangeFirebaseToken(idToken) {
  const res = await fetch(apiUrl("/api/auth/firebase"), {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ id_token: idToken }),
  });
  const payload = await safeJson(res);
  if (!res.ok) {
    throw new Error(payload?.detail || "Firebase sign in failed.");
  }
  return payload;
}

function applyAuthPayload(data, options = {}) {
  const { closeModal = true, toastMessage = "Signed in." } = options;
  state.user = data.user;
  state.access = data.access;
  setToken(data.token);
  updateAccountLabel();
  syncAuthControls();
  if (closeModal && el.auth?.open) el.auth.close();
  if (el.authPass) el.authPass.value = "";
  if (el.authConfirm) el.authConfirm.value = "";
  setAuthStatus("");
  if (toastMessage) toast(toastMessage, "success");
}

async function completeFirebaseUserAuth(user, options = {}) {
  const idToken = await user.getIdToken(true);
  const payload = await exchangeFirebaseToken(idToken);
  applyAuthPayload(payload, options);
  return payload;
}

async function clearFirebaseBrowserSession() {
  if (!firebaseAuthEnabled()) return true;
  try {
    const firebase = await getFirebaseClient();
    if (firebase.auth.currentUser) {
      await firebase.signOut(firebase.auth);
    }
    return true;
  } catch (error) {
    console.warn("Failed to clear Firebase browser session.", error);
    return false;
  }
}

function shouldUseRedirectFallback(error) {
  return ["auth/popup-blocked", "auth/operation-not-supported-in-this-environment"].includes(error?.code);
}

async function firebaseEmailPasswordAuth(email, password, isRegister) {
  const firebase = await getFirebaseClient();
  const userCredential = isRegister
    ? await firebase.createUserWithEmailAndPassword(firebase.auth, email, password)
    : await firebase.signInWithEmailAndPassword(firebase.auth, email, password);

  let verificationSent = false;
  if (isRegister && !userCredential.user.emailVerified) {
    try {
      await firebase.sendEmailVerification(userCredential.user);
      verificationSent = true;
    } catch (error) {
      console.warn("Failed to send verification email.", error);
    }
  }
  return { user: userCredential.user, verificationSent };
}

async function localEmailPasswordAuth(email, password, isRegister) {
  const path = isRegister ? "/api/auth/register" : "/api/auth/login";
  const res = await fetch(apiUrl(path), {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ email, password }),
  });
  const payload = await safeJson(res);
  if (!res.ok) {
    throw new Error(payload?.detail || "Sign in failed.");
  }
  return payload;
}

function shouldFallbackToLocalEmailAuth(error) {
  return ["auth/operation-not-allowed", "auth/configuration-not-found", "OPERATION_NOT_ALLOWED", "CONFIGURATION_NOT_FOUND"].includes(
    rawFirebaseCode(error)
  );
}

async function signInWithProvider(providerKey) {
  const providerConfig = PROVIDER_CONFIG[providerKey];
  if (!providerConfig) return;
  if (!firebaseAuthEnabled()) {
    setAuthStatus("Social sign-in is not enabled right now. Use email instead.", "error");
    return;
  }

  const action = isRegisterMode() ? "Creating account" : "Opening";
  setAuthStatus(`${action} with ${providerConfig.label}…`, "info");

  try {
    const firebase = await getFirebaseClient();
    const provider = providerConfig.build(firebase);
    let userCredential;

    try {
      userCredential = await firebase.signInWithPopup(firebase.auth, provider);
    } catch (error) {
      if (shouldUseRedirectFallback(error)) {
        setAuthStatus(`Opening ${providerConfig.label} in your browser…`, "info");
        await firebase.signInWithRedirect(firebase.auth, provider);
        return;
      }
      throw error;
    }

    await completeFirebaseUserAuth(userCredential.user, {
      toastMessage: isRegisterMode()
        ? `${providerConfig.label} account ready.`
        : `Signed in with ${providerConfig.label}.`,
    });
  } catch (error) {
    setAuthStatus(mapFirebaseError(error, providerKey), error?.code === "auth/popup-blocked" ? "info" : "error");
  }
}

async function authSubmit() {
  const email = el.authEmail?.value.trim().toLowerCase() || "";
  const password = el.authPass?.value || "";
  const isRegister = isRegisterMode();

  if (!validateEmail(email)) {
    setAuthStatus("Enter a valid email address.", "error");
    return;
  }
  if (!password) {
    setAuthStatus("Enter your password.", "error");
    return;
  }
  if (isRegister) {
    const passwordMessage = validatePassword(password);
    if (passwordMessage) {
      setAuthStatus(passwordMessage, "error");
      return;
    }
    if ((el.authConfirm?.value || "") !== password) {
      setAuthStatus("Passwords do not match yet.", "error");
      return;
    }
  }

  setAuthStatus(isRegister ? "Creating account…" : "Signing in…", "info");

  try {
    if (firebaseAuthEnabled()) {
      try {
        const firebaseData = await firebaseEmailPasswordAuth(email, password, isRegister);
        await completeFirebaseUserAuth(firebaseData.user, {
          toastMessage: isRegister
            ? firebaseData.verificationSent
              ? "Account created. Check your inbox to verify your email."
              : "Account created."
            : "Signed in.",
        });
        return;
      } catch (error) {
        if (!shouldFallbackToLocalEmailAuth(error)) throw error;
        console.warn("Firebase email/password is unavailable; using local auth fallback.", error);
      }
    }

    const payload = await localEmailPasswordAuth(email, password, isRegister);
    applyAuthPayload(payload, {
      toastMessage: isRegister ? "Account created." : "Signed in.",
    });
  } catch (error) {
    setAuthStatus(mapFirebaseError(error), "error");
  }
}

export async function restoreSession() {
  await restoreSessionFromStorage();
  updateAccountLabel();
  syncAuthControls();

  if (!state.token) return;
  try {
    const res = await apiFetch("/api/auth/me");
    if (!res.ok) {
      if (res.status === 401 || res.status === 403) {
        setToken(null);
        state.user = null;
        state.access = null;
        updateAccountLabel();
        syncAuthControls();
      }
      return;
    }
    const data = await res.json();
    state.user = data.user;
    state.access = data.access;
    updateAccountLabel();
    syncAuthControls();
  } catch (error) {
    console.warn("Failed to restore backend session.", error);
  }
}

export async function restoreFirebaseIdentitySession() {
  if (!firebaseAuthEnabled() || state.token) return false;

  try {
    const firebase = await getFirebaseClient();
    let redirectResult = null;

    try {
      redirectResult = await firebase.getRedirectResult(firebase.auth);
    } catch (error) {
      console.warn("Failed to recover redirect sign-in.", error);
      setAuthStatus(mapFirebaseError(error), "error");
      return false;
    }

    const user = redirectResult?.user || firebase.auth.currentUser;
    if (!user) return false;

    await completeFirebaseUserAuth(user, {
      closeModal: false,
      toastMessage: redirectResult?.user ? "Signed in." : null,
    });
    return true;
  } catch (error) {
    console.warn("Failed to restore Firebase identity session.", error);
    return false;
  }
}

async function billingSubmit() {
  const name = el.billingName.value.trim();
  const last4 = el.billingLast4.value.trim();
  if (!name || last4.length !== 4) return;

  el.billingStatus.textContent = "Processing...";
  try {
    const res = await apiFetch("/api/billing/pay-once", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ cardholder_name: name, card_last4: last4 }),
    });
    if (!res.ok) {
      const err = await safeJson(res);
      el.billingStatus.textContent = err.detail || "Payment failed.";
      return;
    }
    const data = await res.json();
    state.access = data.access;
    el.billing.close();
    toast("Unlocked. Welcome back.", "success");
  } catch (error) {
    console.warn("Billing submission failed.", error);
    el.billingStatus.textContent = "Network error.";
  }
}

export function openAuthModal() {
  if (!el.auth) return;
  if (!el.auth.open) el.auth.showModal();
  setAuthMode(isRegisterMode() ? "register" : "login");
  syncAuthControls();
}

export async function continueAsGuest() {
  const firebaseCleared = await clearFirebaseBrowserSession();
  setToken("guest-bypass");
  state.user = { email: "Guest" };
  state.access = null;
  updateAccountLabel();
  syncAuthControls();
  if (el.auth?.open) el.auth.close();
  toast(
    firebaseCleared ? "Continuing as guest." : "Continuing as guest. Social session will clear when secure sign-out succeeds.",
    "success",
    2600
  );
}

export async function signOut() {
  try {
    await apiFetch("/api/auth/logout", { method: "POST" });
  } catch (error) {
    console.warn("Backend sign-out failed.", error);
  }

  const firebaseCleared = await clearFirebaseBrowserSession();
  state.user = null;
  state.access = null;
  setToken(null);
  updateAccountLabel();
  syncAuthControls();
  toast(
    firebaseCleared ? "Signed out." : "Signed out locally. Secure provider sign-out will retry later.",
    "success"
  );
}

export function wireAuthUi() {
  el.account?.addEventListener("click", () => openAuthModal());

  el.tabLogin.addEventListener("click", () => setAuthMode("login"));
  el.tabRegister.addEventListener("click", () => setAuthMode("register"));

  el.authCard.addEventListener("submit", (event) => {
    event.preventDefault();
    authSubmit();
  });

  el.authEmail?.addEventListener("input", () => {
    if (el.authStatus?.dataset.tone === "error") setAuthStatus("");
  });
  el.authPass?.addEventListener("input", () => {
    updatePasswordRules();
    if (el.authStatus?.dataset.tone === "error") setAuthStatus("");
  });
  el.authConfirm?.addEventListener("input", () => {
    if (el.authStatus?.dataset.tone === "error") setAuthStatus("");
  });

  el.authGoogle?.addEventListener("click", () => signInWithProvider("google"));
  el.authMicrosoft?.addEventListener("click", () => signInWithProvider("microsoft"));
  el.authApple?.addEventListener("click", () => signInWithProvider("apple"));

  el.authGuest.addEventListener("click", () => {
    void continueAsGuest();
  });
  el.authLogout.addEventListener("click", () => {
    void signOut();
  });

  el.billingCard.addEventListener("submit", (event) => {
    event.preventDefault();
    billingSubmit();
  });

  const providerButtons = [el.authGoogle, el.authMicrosoft, el.authApple].filter(Boolean);
  providerButtons.forEach((button) => {
    button.disabled = !firebaseAuthEnabled();
  });

  setAuthMode("login");
  syncAuthControls();
}
