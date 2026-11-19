# BrightMaps — App Store Rejection Risk Report

**Prepared for:** Insite / BrightMaps v1.0 submission  
**Date:** July 2025  
**Reviewer:** Pre-submission compliance audit

---

## Executive Summary

This report ranks the top 10 App Store rejection risks for BrightMaps v1.0, based on Apple's App Review Guidelines and common rejection patterns for navigation apps. Each risk is rated by severity, current status, and recommended action.

---

## Risk Rankings

### 1. Physical Harm from Navigation Instructions
**Apple Guideline:** 1.4 — Physical Harm  
**Severity:** 🔴 High  
**Current Status:** ✅ Fixed

Apple rejects apps that could cause physical harm if users follow instructions blindly. Navigation apps are a specific callout in Guideline 1.4.

**What's done:**
- Navigation safety disclaimer added to Onboarding (first launch)
- Navigation disclaimer included in Terms of Service
- Crime/safety scores include "statistical only" context in UI

**Recommended action:** Ensure the onboarding disclaimer screen cannot be skipped without user acknowledgment (e.g., requires tap on "I Understand" before proceeding). Verify this is enforced in `OnboardingView.swift`.

---

### 2. Privacy — Location Usage Description Inadequacy
**Apple Guideline:** 5.1.1 — Data Collection and Storage  
**Severity:** 🔴 High  
**Current Status:** ✅ Fixed (verify string quality)

Apple requires NSLocationWhenInUseUsageDescription and NSLocationAlwaysAndWhenInUseUsageDescription to explain *specifically* why location is needed, not just "for navigation."

**Recommended action:** Verify `Info.plist` usage strings are specific. Suggested text:
- `NSLocationWhenInUseUsageDescription`: *"BrightMaps uses your location to provide real-time turn-by-turn navigation, calculate shaded routes based on your position, and show nearby places."*
- `NSLocationAlwaysAndWhenInUseUsageDescription`: *"BrightMaps uses your location in the background to continue navigation guidance when the app is not in the foreground."*

---

### 3. Background Location — Justification Required
**Apple Guideline:** 5.1.1 — Background Location  
**Severity:** 🔴 High  
**Current Status:** ⚠️ Needs Action (verify)

Apps requesting background location must have a strong, user-visible reason. Apple may ask for a demo of the background location use case.

**What's done:**
- Background modes include `location` (declared in entitlements) ✅

**Recommended action:**
- Confirm `UIBackgroundModes` includes `location` in `Info.plist`
- Ensure the app visibly uses background location only during active navigation sessions (not persistently)
- Add UI indicator (e.g., blue status bar) during background navigation to demonstrate to reviewers that background location is user-initiated and clearly scoped

---

### 4. Account Deletion Requirement
**Apple Guideline:** 5.1.1(v) — Account Deletion  
**Severity:** 🔴 High  
**Current Status:** ✅ Fixed

Since June 2023, Apple requires all apps with account creation to offer in-app account deletion.

**What's done:**
- Account deletion UI present in Settings ✅

**Recommended action:** Verify the delete flow: (1) clearly labeled, (2) confirms deletion with user, (3) actually deletes Firebase account and associated data, (4) is not buried more than 2 taps deep from Settings.

---

### 5. PrivacyInfo.xcprivacy — API Reason Codes
**Apple Guideline:** Privacy Manifest Requirements (effective May 2024)  
**Severity:** 🔴 High  
**Current Status:** ✅ Fixed

Apple requires a `PrivacyInfo.xcprivacy` file declaring all "required reason API" usages.

**What's done:**
- `PrivacyInfo.xcprivacy` created with 4 API reason codes ✅

**Recommended action:**
- Audit all SDKs (Firebase, Google Maps) for their own `PrivacyInfo.xcprivacy` files — third-party SDKs must also declare their usage
- Run `xcodebuild -showBuildSettings | grep PRIVACY` to confirm the manifest is included in the build
- Test with Instruments → Privacy Report to catch any undeclared API usage

---

### 6. App Completeness / Demo Account
**Apple Guideline:** 2.1 — App Completeness  
**Severity:** 🟡 Medium  
**Current Status:** ⚠️ Needs Action

Apple requires all features to work during review. If your backend is unavailable or routes return errors, the app may be rejected for incomplete functionality.

**Recommended action:**
- Provide a **demo account** in the App Review notes: `reviewer@brightmaps.app` / `ReviewDemo2025!` (or similar)
- Ensure the backend server (`api.brightmaps.app` or equivalent) is live and responsive during review periods
- Implement graceful fallback UI for offline/error states — ensure the app never shows a blank screen or unhandled crash when API calls fail
- Test with network throttling (Network Link Conditioner) to verify all error states are handled

---

### 7. App Tracking Transparency (ATT)
**Apple Guideline:** 5.1.2 — Data Use and Sharing  
**Severity:** 🟡 Medium  
**Current Status:** ✅ Acceptable (verify)

If BrightMaps does not use advertising identifiers (IDFA) or cross-app tracking, ATT is not required. Navigation apps with only first-party analytics are generally exempt.

**Recommended action:**
- Confirm no advertising SDK is included (AdMob, Facebook Audience Network, etc.)
- Confirm Firebase Analytics is configured with `isAnalyticsCollectionEnabled = false` or only uses first-party, non-cross-app data
- If any third-party analytics SDK is added in future, add `NSUserTrackingUsageDescription` and the ATT permission request

---

### 8. Accurate Metadata and Screenshots
**Apple Guideline:** 2.3 — Accurate Metadata  
**Severity:** 🟡 Medium  
**Current Status:** ⚠️ Needs Action

App Store screenshots must accurately represent the app. Using UI that doesn't match the shipping build is a common rejection reason.

**Recommended action:**
- Capture screenshots from the actual shipping build (not mockups)
- All screenshots must be taken on a real iPhone or the official simulator at the correct resolution (6.7" for 15 Pro Max)
- Do not show placeholder text, test data, or "(null)" values in screenshots
- If shade heatmap requires a live API, ensure screenshots show the real heatmap (not blank map tiles)

---

### 9. Guideline 4.2 — Minimum Functionality
**Apple Guideline:** 4.2 — Minimum Functionality  
**Severity:** 🟡 Medium  
**Current Status:** ✅ Acceptable

Apple may reject apps that are "too simple" or just a web view wrapper. BrightMaps has substantial native functionality.

**Recommended action:**
- Ensure the app does not fallback to WebView for core navigation features
- Verify all routes, overlays, and navigation work without internet where possible (graceful offline messaging)
- Confirm the app provides meaningful value beyond a simple API call + map display

---

### 10. Guideline 3.1.3 — Sign In with Apple
**Apple Guideline:** 3.1.3(a) — Sign In with Apple  
**Severity:** 🟢 Low  
**Current Status:** ⚠️ Needs Action

Apple requires Sign in with Apple to be offered if any third-party login (e.g., Google Sign-In via Firebase) is offered as an option.

**Recommended action:**
- If BrightMaps offers Google Sign-In, Sign in with Facebook, or any other third-party OAuth login, Sign in with Apple must also be offered as an equivalent option
- If only email/password login is offered (no third-party OAuth), Sign in with Apple is not required
- Verify which auth methods are shown in the login UI and confirm compliance

---

## Summary Table

| # | Risk | Guideline | Severity | Status |
|---|------|-----------|----------|--------|
| 1 | Physical harm / nav disclaimer | 1.4 | 🔴 High | ✅ Fixed |
| 2 | Location usage description quality | 5.1.1 | 🔴 High | ✅ Fixed — verify strings |
| 3 | Background location justification | 5.1.1 | 🔴 High | ⚠️ Verify |
| 4 | Account deletion in-app | 5.1.1(v) | 🔴 High | ✅ Fixed |
| 5 | PrivacyInfo.xcprivacy completeness | Privacy Manifest | 🔴 High | ✅ Fixed |
| 6 | App completeness / live backend | 2.1 | 🟡 Medium | ⚠️ Needs Action |
| 7 | App Tracking Transparency | 5.1.2 | 🟡 Medium | ✅ Acceptable |
| 8 | Screenshot accuracy | 2.3 | 🟡 Medium | ⚠️ Needs Action |
| 9 | Minimum functionality | 4.2 | 🟡 Medium | ✅ Acceptable |
| 10 | Sign in with Apple parity | 3.1.3(a) | 🟢 Low | ⚠️ Verify |

---

## Pre-Submission Checklist (Already Completed)

- [x] `PrivacyInfo.xcprivacy` with 4 API reason codes
- [x] Navigation safety disclaimer in Onboarding
- [x] `UIRequiredDeviceCapabilities`: arm64 + location-services + gps
- [x] Portrait-only orientation lock
- [x] Privacy Policy + Terms of Service links in Settings
- [x] OSM attribution in Settings footer
- [x] Background modes: location, fetch, audio (audio for TTS voice nav)
- [x] Firebase auth + account deletion UI
- [x] ATS: `NSAllowsLocalNetworking` only (no broad localhost ATS exception)
- [x] No `NSSpeechRecognitionUsageDescription` (not using STT)
- [x] No `NSMotionUsageDescription` (not using CMMotion)

---

## Items Requiring Action Before Submission

1. **Verify onboarding disclaimer requires acknowledgment** (tap to confirm, cannot skip)
2. **Review location usage description strings** for specificity
3. **Confirm background location UI indicator** is shown during active navigation
4. **Prepare demo account** for App Review notes
5. **Capture real screenshots** from shipping build (not mockups)
6. **Verify Sign in with Apple** — required if Google/social OAuth is offered
7. **Audit Firebase + Google Maps SDK** `PrivacyInfo.xcprivacy` files are included
