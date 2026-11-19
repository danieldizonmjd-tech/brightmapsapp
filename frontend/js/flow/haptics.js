/**
 * Haptic feedback — Capacitor Haptics plugin on iOS native,
 * navigator.vibrate() fallback on web.
 */
function _h() {
  return window.Capacitor?.Plugins?.Haptics ?? null;
}

export function hapticLight() {
  try {
    const h = _h();
    if (h) h.impact({ style: "LIGHT" });
    else navigator.vibrate?.(8);
  } catch (_) {}
}

export function hapticMedium() {
  try {
    const h = _h();
    if (h) h.impact({ style: "MEDIUM" });
    else navigator.vibrate?.(20);
  } catch (_) {}
}

export function hapticHeavy() {
  try {
    const h = _h();
    if (h) h.impact({ style: "HEAVY" });
    else navigator.vibrate?.(40);
  } catch (_) {}
}

export function hapticSuccess() {
  try {
    const h = _h();
    if (h) h.notification({ type: "SUCCESS" });
    else navigator.vibrate?.([8, 60, 8]);
  } catch (_) {}
}

export function hapticError() {
  try {
    const h = _h();
    if (h) h.notification({ type: "ERROR" });
    else navigator.vibrate?.([30, 40, 30]);
  } catch (_) {}
}

export function hapticSelection() {
  try {
    const h = _h();
    if (h) h.selectionChanged();
    else navigator.vibrate?.(5);
  } catch (_) {}
}
