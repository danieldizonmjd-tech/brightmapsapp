"use strict";

// ─── 1. SCROLL REVEAL ──────────────────────────────────────────────────────────
(function initScrollReveal() {
  const elements = document.querySelectorAll(".reveal");
  if (!elements.length) return;

  const observer = new IntersectionObserver(
    (entries) => {
      entries.forEach((entry) => {
        if (entry.isIntersecting) {
          const delay = parseFloat(entry.target.dataset.delay || 0) * 1000;
          setTimeout(() => {
            entry.target.classList.add("is-visible");
          }, delay);
          observer.unobserve(entry.target);
        }
      });
    },
    { threshold: 0.12, rootMargin: "0px 0px -40px 0px" }
  );

  elements.forEach((el) => observer.observe(el));
})();


// ─── 2. ROUTE LINE ANIMATION ───────────────────────────────────────────────────
(function initRouteAnimation() {
  const path = document.getElementById("route-path");
  if (!path) return;

  const motionQuery = window.matchMedia("(prefers-reduced-motion: reduce)");
  if (motionQuery.matches) {
    path.style.strokeDashoffset = "0";
    return;
  }

  // Measure the path length and set initial stroke-dash state
  let length = 2400;
  try { length = path.getTotalLength(); } catch (e) {}

  path.style.strokeDasharray  = String(length);
  path.style.strokeDashoffset = String(length);

  const section = document.getElementById("route");
  if (!section) return;

  const observer = new IntersectionObserver(
    (entries) => {
      entries.forEach((entry) => {
        if (entry.isIntersecting) {
          // Small rAF delay so CSS transition fires after paint
          requestAnimationFrame(() => {
            path.classList.add("is-drawn");
            path.style.strokeDashoffset = "0";
          });
          observer.unobserve(entry.target);
        }
      });
    },
    { threshold: 0.25 }
  );

  observer.observe(section);
})();


// ─── 3. EMAIL FORM ─────────────────────────────────────────────────────────────
(function initEmailForm() {
  const form   = document.getElementById("email-form");
  const input  = document.getElementById("email-input");
  const submit = document.getElementById("email-submit");
  if (!form || !input || !submit) return;

  const isValidEmail = (v) => /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(v.trim());

  form.addEventListener("submit", (e) => {
    e.preventDefault();
    const email = input.value.trim();

    if (!isValidEmail(email)) {
      input.style.borderBottom = "2px solid #c9622f";
      input.addEventListener("input", function reset() {
        input.style.borderBottom = "";
        input.removeEventListener("input", reset);
      });
      input.focus();
      return;
    }

    // Success
    input.disabled  = true;
    submit.disabled = true;
    submit.textContent = "✓ You're on the list!";
    submit.style.color = "#2d5a3d";
  });
})();


// ─── 4. HERO STAGGER ───────────────────────────────────────────────────────────
// data-delay attrs set inline in HTML drive the reveal timing.
// This IIFE is a no-op placeholder for any future hero-specific JS.
(function initHeroStagger() {})();
