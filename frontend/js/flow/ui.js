import { el, state } from "./state.js";
import { hapticError, hapticSuccess } from "./haptics.js";

export function toast(msg, kind = "info", ms = 3200) {
  if (kind === "error") hapticError();
  else if (kind === "success") hapticSuccess();

  const node = document.createElement("div");
  node.className = `wm-toast-item ${kind === "error" ? "is-error" : kind === "success" ? "is-success" : ""}`;
  node.textContent = msg;
  el.toast.appendChild(node);

  window.setTimeout(() => {
    node.style.opacity = "0";
    node.style.transform = "translateY(8px) scale(0.98)";
    window.setTimeout(() => node.remove(), 260);
  }, ms);
}

export function setLoading(on) {
  el.loading.hidden = !on;
}

export function setHud(text) {
  if (!text) {
    el.hud.hidden = true;
    el.hudPill.textContent = "";
    return;
  }
  el.hud.hidden = false;
  el.hudPill.textContent = text;
}

export function updateAccountLabel() {
  const label = state.user?.email
    ? state.user.email
    : state.token === "guest-bypass"
      ? "Guest"
      : "Sign in";
  if (!el.account) return;
  el.account.setAttribute("aria-label", label);
  el.account.title = label;

  const badge = el.account.querySelector(".wm-account-badge");
  if (!badge) return;

  if (!state.token) {
    badge.hidden = true;
    badge.textContent = "";
    return;
  }

  badge.hidden = false;
  badge.textContent = state.token === "guest-bypass"
    ? "G"
    : (state.user?.email?.trim()?.charAt(0)?.toUpperCase() || "A");
}
