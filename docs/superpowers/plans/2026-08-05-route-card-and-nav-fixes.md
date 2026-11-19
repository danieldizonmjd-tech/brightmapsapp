# Route Card PQS Integration, Route-Line Toggle Redesign, Nav Accuracy Fix — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Four independent iOS fixes/additions, picked from the frontend ideas board and one live-nav correctness bug the founder flagged directly: (1) fix the PQS badge/detail that's dead code on `RouteComparisonCard`, (2) add a PQS stress bar to both route cards mirroring the existing shade bar, (3) redesign the generic route-line mode toggle into something that actually looks like BrightMaps, (4) close a real gap in the live-nav step-advancement logic where GPS accuracy isn't checked before advancing to the next turn.

**Architecture:** Tasks 1-3 are presentation-only SwiftUI changes against data the app already fetches (`route.pathQuality`, `RouteLineDisplayMode`) — no backend or model changes. Task 4 is a client-side correctness fix mirroring a pattern (`_fix_trustworthy`) that already exists and is proven on the backend (`backend/nav_session_manager.py`), just never ported to the client's own local step-advance path. All four are independent of each other and touch different files, so they can be executed in any order or in parallel.

**Tech Stack:** Swift 5.9 / SwiftUI, `ios-native/BrightMaps/BrightMaps v2/`.

---

## Codebase facts this plan relies on (verified 2026-08-05, before writing this plan)

1. **`RouteComparisonCard.swift` has two competing, non-integrated card layouts in the same file.** The live one — actually rendered by `body` (line 745), which calls only `cardHero` (line 786) — uses the dark-hero visual language: `Color.canopyGreen` background, `Color.electricGreen`/`Color.white.opacity(...)` text, `.brightSmall`/`.brightNano` fonts. A second, older layout — `headerRow` (1091), `contextualBadgeRow` (1155), `summaryLine` (1216), `cardBackground` (1258) — is fully written, contains the PQS badge + Pro crossing-detail logic (lines 1167-1185), but is **never called from `body`** and uses a different, lighter color-token system (`Color.labelPrimary`, `Color.cardBackground`) that doesn't match the live card's dark hero. This is why the PQS badge shows correctly on `RouteOptionCard.swift` (which has only one, live layout — see fact 2) but not on `RouteComparisonCard`.
2. **`RouteOptionCard.swift` already has the correct, working reference implementation** for the PQS badge — read lines 379-408 (walking) and the equivalent cycling-content block before writing anything: a capsule badge (`car.fill` icon + `pathQuality.label` text, colored via a local `pathQualityColor(_:)` helper at 12% background opacity) plus, below it, a `FeatureGate.isEnabled(.pathQualityCrossingDetail)`-gated `Text(detail)` in `.brightNano`/`Color.labelSecondary`. This exact pattern — not the dead `contextualBadgeRow` — is what to port into `RouteComparisonCard`'s `cardHero`, restyled for the dark-hero background (dead code's `Color.labelSecondary` etc. is tuned for a light card and needs adapting, not copy-pasting verbatim).
3. **Both cards already have a single-value shade bar to mirror**, not a multi-point sparkline: `RouteOptionCard.swift`'s private `ShadeCoverageBar` (top of file, lines 4-70-ish) — sun icon → animated gradient capsule progress bar → tree icon, with a label row underneath (`"Shade coverage - {source}"` on the left, `"{score}%"` on the right, color-coded by score band). This is the actual component to build a PQS-stress twin of — not `ShadeTimelineSparkline.swift` (that's a different, unrelated component: an hour-of-day forecast chart used in `WalkingForecastView`, not a per-route card element). Confirm whether `RouteComparisonCard` has its own equivalent shade-bar component or reuses/references `ShadeCoverageBar` before deciding where the new stress-bar component should live (shared file vs. per-card private struct) — read both files' current shade-bar usage first.
4. **The route-line mode toggle is `routeLineModeControl`, a computed property in `HomeView.swift` (lines 489-533)**, driven by `RouteLineDisplayMode` (`AppState.swift:671`, cases `shade`/`elevation`/`stress`, each with `displayName`/`icon`/`legendEntries`). It renders as a row of plain SF Symbol icons in a black-opacity capsule (active state = amber-filled circle) plus a 2-column legend grid below, sitting in the map's weather-widget slot during route preview/active nav (`isShowingRouteLineControl`, line 467). This is generic — no brand typography, no logo mark, no BrightMaps color identity beyond the single amber active-dot. It replaces the weather widget in the exact same screen slot (`weatherOrRouteLineControl`, line 477) — any redesign must keep working within that same slot/sizing contract (compact enough not to overflow, see the existing comment on line 485-488 about why the legend uses a 2-column grid).
5. **Brand components already exist elsewhere to draw from for the redesign**: `BrightMapsLogoMark(size:glow:)` (used in `RouteComparisonCard.swift:791`), the `.brightNano`/`.brightSmall`/`.brightMicro`/`.brightCaption` font scale, `Color.electricGreen`/`Color.canopyGreen`/`Color.brightAmber`/`Color.forestGreen`. Task 3 should draw on these rather than inventing new tokens — read a few of these usages in context (e.g. `RouteComparisonCard.swift`'s `cardHero`) to get a feel for the app's actual visual voice before redesigning.
6. **Live-nav step advancement is genuinely position-based** (confirmed by direct investigation, not assumed) — `NavigationSessionManager.swift`'s `advanceLocalStepIfNeeded(_:)` (line 757) projects the live `CLLocation` onto a pre-built route polyline and compares arc-length-traveled against each step's cumulative end-distance (`stepEndDistanceFromStart`), with a fallback to a 20m crow-flies radius check if the polyline cache isn't ready. It is called synchronously from `sendLocationUpdate` (line 332) on every real `CLLocationManagerDelegate` callback — not on a timer. **The real, confirmed gap**: unlike the backend's equivalent logic (`nav_session_manager.py`), the client's `advanceLocalStepIfNeeded` never checks `location.horizontalAccuracy` before trusting a fix enough to advance. A single noisy GPS fix (common in dense urban canyons — exactly BrightMaps' target environment) can project further along the route than the user has actually walked, and because `fallbackStepIndex` only ever increases (`while ... { fallbackStepIndex += 1 }`, and the WebSocket sync takes `max(...)`), one bad fix permanently skips a step with no way to self-correct. This produces exactly the symptom "the app just moved on without me," even though the mechanism is genuinely position-based, not time-based.
7. **The backend already solved this exact problem and the fix pattern to mirror is `_fix_trustworthy`** (`backend/nav_session_manager.py:31-49`): `accuracy_m <= threshold_m` where `threshold_m` is *the same distance threshold the decision itself is being evaluated against* (30m for segment-advance, 50m for off-route, 20m for arrival) — not one single global accuracy cutoff reused everywhere. Missing/`nil` accuracy is treated as trustworthy (backward compatible with older clients that don't report it). The client's existing `gpsSignalLost` flag (`horizontalAccuracy < 0 || > 80`, set in `sendLocationUpdate` right after `advanceLocalStepIfNeeded` is called) is a *different*, coarser check for a *different* purpose (a signal-lost UI indicator) and currently doesn't gate step advancement at all — don't just reuse it as-is; follow the backend's per-threshold pattern instead.

---

### Task 1: Fix the dead PQS badge on RouteComparisonCard

**Files:**
- Modify: `ios-native/BrightMaps/BrightMaps v2/Views/RouteComparison/RouteComparisonCard.swift`

- [ ] **Step 1: Read first.** Read `cardHero` (786-900) and `contextualBadgeRow` (1155-1213) in full, plus `RouteOptionCard.swift`'s working PQS badge block (~370-410) as the visual/behavioral reference. Confirm `hasPathQualityBadge` (1140) and `pathQualityTint(_:)` (1146) — both already correctly implemented, just currently only consumed by the dead `contextualBadgeRow` — are reusable as-is.

- [ ] **Step 2: Port the PQS badge + detail into `cardHero`.** Add a new block inside `cardHero`'s `VStack` (786-898) — a sensible spot is right after `shadeSummaryRow` (895-897), so shade and traffic-stress info sit adjacent, matching the "same reach as shade" framing this work is part of:
  ```swift
  if hasPathQualityBadge, let pathQuality = sourceRoute?.pathQuality {
      HStack(spacing: 4) {
          Image(systemName: "car.fill")
              .font(.system(size: 10, weight: .semibold))
          Text(pathQuality.label)
              .font(.brightNano.weight(.semibold))
      }
      .foregroundStyle(pathQualityTint(pathQuality.label))
      .padding(.horizontal, 9)
      .padding(.vertical, 5)
      .background(pathQualityTint(pathQuality.label).opacity(0.16), in: Capsule())

      if FeatureGate.isEnabled(.pathQualityCrossingDetail), let detail = pathQuality.detail as String?, !detail.isEmpty {
          Text(detail)
              .font(.brightNano)
              .foregroundStyle(Color.white.opacity(0.74))
              .lineLimit(2)
              .fixedSize(horizontal: false, vertical: true)
      }
  }
  ```
  This is a behavior contract, not literal code to paste blindly — check the real property names on `RoutePathQuality` (`sourceRoute?.pathQuality`) before writing this, and adjust the opacity/background values by eye against the dark `Color.canopyGreen` hero (the dead code's `Color.labelSecondary`/light-card opacities won't read correctly here — `Color.white.opacity(...)` is the live card's actual pattern, see `shadeSummaryRow`'s text styling for the exact opacities already proven to work on this background: `0.94` for primary text, `0.74` for secondary, `0.58` for tertiary).

- [ ] **Step 3: Decide what to do with the now-more-clearly-dead code.** `contextualBadgeRow`, `headerRow`, `summaryLine`, `cardBackground` remain unused after this change (they were unused before it too). Do not delete them as part of this task — that's a separate, already-tracked cleanup item (a background-task suggestion exists for this file from earlier work). Leave them in place; this task only makes the PQS badge visible via `cardHero`, it does not clean up the dead alternate layout.

- [ ] **Step 4: Build.** `cd ios-native && xcodebuild -workspace "BrightMaps v2.xcworkspace" -scheme "BrightMaps" -destination "id=980E70AD-3DE8-4C12-AE12-9911ED144F22" -configuration Debug build 2>&1 | tail -5` (boot simulator first if needed: `xcrun simctl boot 980E70AD-3DE8-4C12-AE12-9911ED144F22`, ignore error if already booted). Real `** BUILD SUCCEEDED **` required.

- [ ] **Step 5: Visual sanity check.** If the simulator can be driven (via computer-use or screenshot tooling available in this environment), navigate to a route comparison screen with a route that has a scored `pathQuality` and confirm the badge renders legibly against the dark hero background — text contrast is the main risk here. If the sandbox can't drive the simulator UI, note that in the report and rely on the build succeeding + careful color-value review instead.

- [ ] **Step 6: Commit**

```bash
git add "ios-native/BrightMaps/BrightMaps v2/Views/RouteComparison/RouteComparisonCard.swift"
git commit -m "Show PQS badge and crossing detail on RouteComparisonCard's live layout

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 2: Add a PQS stress bar to both route cards

**Files:**
- Modify: `ios-native/BrightMaps/BrightMaps v2/Components/RouteOptionCard.swift`
- Modify: `ios-native/BrightMaps/BrightMaps v2/Views/RouteComparison/RouteComparisonCard.swift`

- [ ] **Step 1: Read first.** Read `RouteOptionCard.swift`'s `ShadeCoverageBar` (private struct, top of file) in full — this is the exact visual pattern to mirror: sun icon, `GeometryReader`-based animated gradient capsule bar, tree icon, then a label row (source text on the left, percentage on the right, color banded by score). Check whether `RouteComparisonCard.swift` has its own shade-bar usage or a different shade-summary treatment (it uses `shadeSummaryRow`, a different, non-bar layout per this plan's codebase-facts section — confirm current state before assuming).

- [ ] **Step 2: Build a `StressLevelBar` component.** Create it as a private struct alongside `ShadeCoverageBar` if both cards can share one file-local component, or duplicate the pattern per-file if that's how `ShadeCoverageBar` itself is structured (check: is `ShadeCoverageBar` `private` and file-scoped, or shared? Match that scoping for the new component — don't make it more broadly shared than the existing pattern already is, and don't duplicate more than necessary either. If it turns out both cards would benefit from one shared component, that's a legitimate small refactor — use judgment, but keep it scoped to just these two components, not a bigger cleanup).

  Visual mapping from `ShadeCoverageBar`'s sun/tree icons: use `car.fill` (already established as the PQS icon everywhere else in this codebase — badges, contextual rows) at both ends, or a calm-to-busy icon pair if that reads better (e.g. a filled circle for "calm" and the same `car.fill` for "busy") — use judgment, but stay consistent with the icon already used for PQS elsewhere in the SAME file (`RouteOptionCard.swift` already uses `car.fill` for the PQS badge — reuse it, don't introduce a second PQS icon in the same card).

  Data mapping: `pathQuality.score` (0-100, higher = calmer) drives the bar fill fraction and the color band (mirror `ShadeCoverageBar`'s score-band color logic, adapted for what makes sense for stress — e.g. high score/calm = green, low score/busy = red, matching `pathQualityColor(_:)`'s existing color logic rather than inventing new bands). Label row: `pathQuality.label` on the left (e.g. "Mostly calm streets"), no separate "source" concept needed (PQS doesn't have a `source` field the way shade does) — simplify the label row accordingly rather than force-fitting shade's exact fields.

  Only render this component when `pathQuality.score != nil` (mirror the existing badge's honest-omission behavior — CLAUDE.md §3.1: never show a bare/fabricated number, and never show the bar at all for unscored routes rather than showing an empty or zero bar).

- [ ] **Step 3: Place it in both cards.** In `RouteOptionCard.swift`, add the new bar immediately after (or before — use judgment on which reads better) the existing `ShadeCoverageBar` usage, in both the walking and cycling content blocks (mirror however `ShadeCoverageBar` itself is used in both places). In `RouteComparisonCard.swift`, add it near the Task 1 PQS badge addition inside `cardHero`, styled for the dark-hero background the same way Task 1's badge was.

- [ ] **Step 4: Build.** Same xcodebuild command as Task 1, Step 4. Real `** BUILD SUCCEEDED **` required.

- [ ] **Step 5: Commit**

```bash
git add "ios-native/BrightMaps/BrightMaps v2/Components/RouteOptionCard.swift" "ios-native/BrightMaps/BrightMaps v2/Views/RouteComparison/RouteComparisonCard.swift"
git commit -m "Add a PQS stress bar to both route cards, mirroring the shade coverage bar

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 3: Redesign the route-line mode toggle

**Files:**
- Modify: `ios-native/BrightMaps/BrightMaps v2/Views/HomeView.swift`

This is the one genuinely open-ended visual-design task in this plan — the plan gives you the constraints and reference points, not a pixel-exact spec. Use real judgment, grounded in what the app's brand identity actually looks like elsewhere in this same codebase (not a generic redesign).

- [ ] **Step 1: Read first.** Read `routeLineModeControl` (`HomeView.swift:489-533`) and its surrounding context (`isShowingRouteLineControl`, `weatherOrRouteLineControl`, `routeLineControlBackground`) in full — understand the slot it occupies (replaces the weather widget during route preview/active nav, same screen position) and the sizing constraint already documented in the comment on lines 485-488 (compact, 2-column legend grid specifically to avoid label clipping — don't regress that fix). Read `RouteLineDisplayMode` (`AppState.swift:671-710ish`) in full for the exact three modes, their icons, and legend entries. Then look at 2-3 places elsewhere in the app that already carry real BrightMaps visual identity — `RouteComparisonCard.swift`'s `cardHero` (particularly its use of `BrightMapsLogoMark`, the green/amber palette, and font scale) is the clearest reference already found during this plan's research.

- [ ] **Step 2: Redesign, keeping the same functional contract.** The control must keep doing exactly what it does now — three tappable modes (shade/elevation/stress), an active-state indicator, and a legend showing what each color in the currently-active mode means — in the same screen slot with the same rough footprint (it can't grow so large it crowds the map or breaks the weather-widget-swap layout). Within that contract, make it feel like a designed BrightMaps element rather than a generic dark capsule of SF Symbols: consider drawing on the app's actual typography (`.brightNano`/`.brightMicro` instead of raw `.system(size:)`), the brand green/amber palette instead of plain black-opacity + amber-dot, and text labels (`mode.displayName`) alongside or instead of icon-only buttons if that reads better at this size — `RouteLineDisplayMode` already exposes `displayName` for exactly this. Don't add motion/animation beyond what's already there (the existing spring animation on mode switch is fine to keep) — this is a restyle, not a new interaction model.

- [ ] **Step 3: Build.** Same xcodebuild command as Task 1. Real `** BUILD SUCCEEDED **` required.

- [ ] **Step 4: Self-review against the constraint.** Before committing, re-read the sizing/slot constraint from Step 1 and confirm the redesigned control still fits its slot without regressing the label-clipping issue the existing comment says was already fixed once (task history: "Fix route-line legend text cutoff" was a prior real bug in this exact component — don't reintroduce it).

- [ ] **Step 5: Commit**

```bash
git add "ios-native/BrightMaps/BrightMaps v2/Views/HomeView.swift"
git commit -m "Restyle the route-line mode toggle to match BrightMaps' visual identity

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 4: Fix GPS-accuracy gating in live-nav step advancement

**Files:**
- Modify: `ios-native/BrightMaps/BrightMaps v2/NavigationSessionManager.swift`

- [ ] **Step 1: Read first.** Read `advanceLocalStepIfNeeded(_:)` (line 757) and `sendLocationUpdate(location:heading:)` (line ~321-334, the caller) in full, plus `backend/nav_session_manager.py`'s `_fix_trustworthy` (lines 31-49) and its two call sites (173, 241) for the exact pattern being ported — same distance-threshold-relative accuracy check, not a single global cutoff. Also read the `gpsSignalLost` assignment right after the `advanceLocalStepIfNeeded` call in `sendLocationUpdate` to confirm its current threshold (80m) and that it does NOT currently gate step advancement (it's set after the fact, for a different, UI-only purpose).

- [ ] **Step 2: Add a Swift equivalent of `_fix_trustworthy`.** Add a small private helper near `advanceLocalStepIfNeeded`, mirroring the backend's docstring reasoning (a fix's accuracy radius must not exceed the distance threshold being evaluated, or the true position could plausibly be on either side of that threshold):
  ```swift
  /// Mirrors backend.nav_session_manager._fix_trustworthy: a GPS fix is only
  /// trusted to drive a threshold-based decision (here, step advancement) if
  /// its own accuracy radius doesn't exceed the distance threshold being
  /// evaluated — otherwise the true position could plausibly be on either
  /// side of that threshold, and acting on it risks a false advance from
  /// GPS noise alone (routine in the dense, building-shaded urban
  /// environments this app targets).
  private func isFixTrustworthy(_ location: CLLocation, thresholdM: Double) -> Bool {
      guard location.horizontalAccuracy >= 0 else { return false }
      return location.horizontalAccuracy <= thresholdM
  }
  ```
  Note the one deliberate divergence from the backend: the backend treats `accuracy_m == None` as trustworthy (a backward-compat allowance for old clients that never reported accuracy at all). On iOS, a negative `horizontalAccuracy` means "invalid fix" (per Apple's own documented semantics), which is a materially different, worse signal than "unreported" — so this Swift version treats negative accuracy as NOT trustworthy, which is the stricter and more correct behavior for a client that always has the option to report a real accuracy value. Don't blindly copy the backend's `None`-is-trustworthy allowance here; it doesn't apply to this platform's actual data semantics.

- [ ] **Step 3: Gate both branches of `advanceLocalStepIfNeeded` on it.** For the polyline/arc-length branch, use the existing 60m off-polyline guard's own threshold: `guard isFixTrustworthy(location, thresholdM: 60) else { return }` before (or combined with) the existing `guard proj.distanceToPolyline < 60 else { return }` check — both should gate the same way, since 60m is this branch's own operative distance threshold, per the backend's per-threshold-not-global-cutoff pattern. For the legacy 20m-radius fallback branch, gate on that branch's own 20m threshold: `guard isFixTrustworthy(location, thresholdM: 20) else { return }` before the `location.distance(from: currentStepLocation) < 20` check. Do not introduce a third, different threshold value — reuse each branch's own existing distance constant so the accuracy gate and the distance check are always evaluated against the same number, matching the backend's exact reasoning.

- [ ] **Step 4: Consider whether a rejected (untrustworthy) fix should surface anywhere in the UI**, or whether silently not-advancing (and waiting for the next, better fix) is sufficient. The backend's equivalent behavior is silent (it just doesn't act on the untrustworthy fix and waits for the next update) — match that unless there's an existing UI affordance for "GPS is degraded right now" that this should also feed (check whether `gpsSignalLost` already drives any visible indicator in `NavigationHUDView.swift`/`ActiveNavigationView.swift` — if so, and if it's a materially different/coarser signal than this new 60m/20m gate, note the distinction in a comment rather than conflating the two into one UI signal).

- [ ] **Step 5: Build.** Same xcodebuild command as Task 1. Real `** BUILD SUCCEEDED **` required.

- [ ] **Step 6: Commit**

```bash
git add "ios-native/BrightMaps/BrightMaps v2/NavigationSessionManager.swift"
git commit -m "Gate live-nav step advancement on GPS fix accuracy, mirroring the backend

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 5: Close-out

- [ ] **Step 1:** Full iOS build green (re-run if Task 4 landed after an earlier task's build check and touched a shared file — it doesn't, per the file list above, but confirm).
- [ ] **Step 2:** Report completion. No backend changes in this plan, no migration, no deploy risk — but per this session's established discipline, still report and hold before any App Store submission / TestFlight push, since that's a separate action from local build success.

---

## Self-review notes (completed during plan authoring)

- **Scope check:** all four tasks are exactly what was asked — the dead badge fix, a stress-bar addition mirroring the existing shade bar (not a from-scratch new visualization), a restyle of the existing toggle (not a new interaction model), and a targeted accuracy-gate fix mirroring an already-proven backend pattern (not a rewrite of the navigation engine). Explicitly did not add a new "Low-Stress" classification badge to the 12-badge system in this pass — that would require backend badge-generation changes and is a bigger, separate piece of work than "fix the badges on the route cards" as asked; flagged as a natural follow-up, not silently done.
- **Placeholder scan:** Task 3 is deliberately open-ended (a real visual-design task, not a spec to follow mechanically) — flagged explicitly as such rather than hidden behind fake-precise code that would just be guessed at anyway. Tasks 1, 2, and 4 all have concrete code/behavior contracts grounded in real, already-read code (`RouteOptionCard`'s working badge, `ShadeCoverageBar`'s exact structure, `_fix_trustworthy`'s exact logic).
- **Type consistency:** `pathQuality.score`/`.label`/`.detail`, `FeatureGate.isEnabled(.pathQualityCrossingDetail)`, `RouteLineDisplayMode`'s case names, and `_fix_trustworthy`'s signature were all confirmed against real current source during plan authoring, not assumed from memory of earlier phases.
