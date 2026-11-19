/**
 * voice.js — Voice navigation using Web Speech API.
 *
 * Provides spoken turn-by-turn instructions during navigation.
 * Degrades gracefully if speechSynthesis is unavailable.
 */

import { state } from "./state.js";

let synth = null;
let supported = false;

// Initialize on first use (not at module load — avoids issues on some browsers)
function ensureSynth() {
  if (synth !== null) return supported;
  if (typeof window.speechSynthesis !== "undefined") {
    synth = window.speechSynthesis;
    supported = true;
  } else {
    synth = false;
    supported = false;
  }
  return supported;
}

/**
 * Speak a navigation instruction aloud.
 * Cancels any pending speech before speaking.
 * Respects the mute toggle in state.nav.voiceMuted.
 */
export function announce(text) {
  if (!ensureSynth()) return;
  if (state.nav.voiceMuted) return;
  if (!text) return;

  // Cancel any queued or in-progress speech
  synth.cancel();

  const utterance = new SpeechSynthesisUtterance(text);
  utterance.lang = "en-US";
  utterance.rate = 1.0;
  utterance.pitch = 1.0;
  utterance.volume = 1.0;

  // Pick a natural-sounding voice if available
  try {
    const voices = synth.getVoices();
    if (voices.length) {
      const preferred = voices.find(
        (v) => v.lang.startsWith("en") && v.name.toLowerCase().includes("natural")
      ) || voices.find(
        (v) => v.lang.startsWith("en") && !v.name.toLowerCase().includes("compact")
      ) || voices.find(
        (v) => v.lang.startsWith("en")
      );
      if (preferred) utterance.voice = preferred;
    }
  } catch {
    // Voice selection is best-effort
  }

  synth.speak(utterance);
}

/**
 * Cancel any in-progress or queued speech.
 */
export function cancelSpeech() {
  if (!ensureSynth()) return;
  synth.cancel();
}

/**
 * Toggle voice mute state. Returns the new muted state.
 */
export function toggleMute() {
  state.nav.voiceMuted = !state.nav.voiceMuted;
  if (state.nav.voiceMuted) {
    cancelSpeech();
  }
  return state.nav.voiceMuted;
}

/**
 * Check if voice navigation is supported in this browser.
 */
export function isVoiceSupported() {
  return ensureSynth();
}
