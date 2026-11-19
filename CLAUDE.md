# BrightMaps — AI Developer Context File
> Use this file as a system prompt or project context for any AI coding assistant (GPT, Claude Code, Cursor, etc.).
> Keep it updated as architecture decisions are made. Last updated: June 2026.

---

## 1. Project Overview

**BrightMaps** is a comfort-first pedestrian and cycling navigation iOS app. The core differentiator is shade-aware routing — the app finds paths that minimize heat exposure by routing through tree canopy and building shadow, then scores the entire route using a multi-factor Composite Pedestrian Comfort Score (CPCS).

- **Tagline:** "The better way there."
- **Domain:** `brightmaps.app`
- **Target platforms:** iOS (iPhone-first, SwiftUI)
- **App Store status:** Pre-submission sprint (targeting submission ~June 2026)
- **Team:** Ilyess Moudden (founder, lead iOS + backend engineer), Daniel Dizon (data infrastructure, outreach)

---

## 2. Tech Stack

### iOS (Frontend)
| Layer | Technology |
|---|---|
| Language | Swift 5.9+ |
| UI Framework | SwiftUI |
| Maps | MapKit (Apple) |
| Navigation | MapKit routing + custom overlay |
| Subscriptions | StoreKit 2 |
| Live Activities | ActivityKit + WidgetKit |
| Dynamic Island | ActivityKit (BrightMapsActivityAttributes) |
| Widgets | WidgetKit (home screen, lock screen, StandBy) |
| Auth | Sign in with Apple |

### Backend
| Layer | Technology |
|---|---|
| Language | Python 3.11 |
| Framework | FastAPI |
| ORM | async SQLAlchemy + asyncpg |
| Migrations | Alembic |
| Database | PostgreSQL + PostGIS (hosted on Supabase) |
| Cache | Redis (hosted on Upstash) |
| Deployment | Railway (Hobby plan, pre-launch) |

### External APIs
| Service | Purpose |
|---|---|
| Google Maps Platform | Multi-modal routing (Routes API) |
| Google Places (New) | POI search for Pro users, rest stop discovery |
| Google Pollen API | Pollen layer data |
| Google Weather API | Primary weather data (heat index, humidity, wind, UV) — WeatherKit was removed entirely |
| OpenAQ | Air quality (AQI) |
| Open-Meteo | Supplemental weather / forecast fallback data |
| OSM / Overpass | Sidewalk completeness tags, road stress classification (static layers only — never queried live on hot paths) |
| NLCD (mrlc.gov) | Tree canopy raster data (6 regional GeoTIFFs) |
| NREL SPA | Solar position algorithm for building shadow geometry |

### Data Infrastructure
- PostGIS is the primary spatial data store for launch cities
- Atlanta: ingested (130k ways, 235k buildings, 513 parks)
- Miami and remaining 23 cities: in progress
- 25 confirmed launch cities spanning Sun Belt, Northeast, Midwest, West Coast
- Building shadow geometry computed via NREL SPA + building footprints
- OSM is used only as a static PostGIS layer — never called live

---

## 3. Architecture Rules (NON-NEGOTIABLE)

These rules exist for good reasons. Never violate them, even when a shortcut seems harmless.

### 3.1 Raw numbers never reach the UI
All sensor data, scores, and computed values are translated to warm human language **server-side** before being sent to the client. The iOS app displays strings and labels, not integers or floats requiring interpretation.

**Example:**
- ❌ Wrong: Send `{ "aqi": 42 }` to the client and format it in Swift
- ✅ Correct: Send `{ "aqi_label": "Good air quality", "aqi_detail": "Air is clean and fresh today." }`

This applies to: AQI, pollen counts, UV index, heat index, CPCS scores, wind speed, humidity, shade percentage, and all other numeric environmental values.

### 3.2 FeatureGate.swift is the single source of truth
All tier/subscription checks must go through `FeatureGate.swift`. Never bypass it, inline a tier check, or duplicate its logic elsewhere in the codebase.

- Free users: degraded/limited access; paywall appears on route start after trial ends
- Pro users: full access to all gated features
- Never add a `if userIsPro` check outside of FeatureGate

### 3.3 Authentication is Apple only
No email/password auth. No magic links. No other OAuth providers.
- Sign in with Apple: native StoreKit/AuthenticationServices flow
- Sign in with Google was removed (never had client-side UI; the backend endpoint and related dead code were deleted) — not currently planned
- Account creation happens as a side effect of the Pro purchase flow, not as a standalone onboarding step

### 3.4 StoreKit 2 only
All IAP and subscription logic uses StoreKit 2. No legacy StoreKit 1 patterns.

**Product IDs:**
- `com.brightmaps.app.monthly.pro` — $4.99/month
- `com.brightmaps.app.annual.pro` — $39.99/year
- (Original `com.brightmaps.app.monthly`/`.annual` IDs were abandoned after their subscription group got stuck in a stale "In Review" state in App Store Connect with no way to resubmit — Apple's fix is a new subscription group with new product IDs, not editing the stuck one.)
- Subscription group: "BrightMaps Pro"
- Trial: 7-day free trial, then auto-renewable subscription
- Local test config: `BrightMaps.storekit` (Xcode StoreKit configuration file)

### 3.5 Google Places (New) is Pro-only
Free tier uses MKLocalSearch. Never call Google Places API for a free user.
- Debounced search (300ms minimum)
- Coordinate throttling on map pan
- Lazy POI detail loading via Swift actor cache
- Field masking on all Places requests
- Backend TTLCache for repeated queries

### 3.6 OSM/Overpass is never called live
OSM data is pre-ingested into PostGIS as static layers. Overpass is a fallback for tag-based classifiers only in non-launch cities — never on the hot routing path.

### 3.7 PostGIS is the hot-path data store
Hot-path routing queries go to PostGIS (Supabase). Overpass is cold-path/fallback only.

### 3.8 Live Activities update every 60 seconds via ActivityKit push
The shared model is `BrightMapsActivityAttributes`. All widget surfaces (Dynamic Island, Lock Screen, StandBy, WidgetKit home screen) read from this single model.

---

## 4. Composite Pedestrian Comfort Score (CPCS)

The CPCS is BrightMaps' core scoring algorithm. It uses a **weakest-link penalized weighted average** across 7 layers.

### 4.1 Layers
| Layer | Notes |
|---|---|
| Heat Index | Computed from temp + humidity (Google Weather API) |
| Humidity | Google Weather API |
| Wind | Google Weather API |
| UV Index | Google Weather API |
| Pollen | Google Pollen API |
| AQI | OpenAQ |
| Shade Coverage | Tree canopy (NLCD) + building shadow geometry (NREL SPA) |

### 4.2 Output format
- Integer 0–100
- Human label appended (e.g., `"74 · Very comfortable"`)
- Never send the raw integer to the UI without the label
- The weakest-link penalty means one very bad layer drags the whole score down disproportionately

### 4.3 CPCS tiers (approximate)
| Score | Label |
|---|---|
| 85–100 | Exceptional |
| 70–84 | Very comfortable |
| 55–69 | Comfortable |
| 40–54 | Moderate |
| 25–39 | Uncomfortable |
| 0–24 | Avoid if possible |

---

## 5. Pro Feature Set

The following features are gated behind BrightMaps Pro. All checks go through `FeatureGate.swift`.

### Currently implemented / in progress
- Shade-aware routing (the core differentiator)
- Google Places search (vs. MKLocalSearch for free)
- Walking/biking forecast (`GET /v1/forecast/walking`)
  - Hero comfort card
  - Smart alerts referencing saved routes by name
  - Mode-toggle scoring (walk vs. bike)
  - Interactive hourly timeline
  - "Best windows" ranking
  - 7-day outlook
- Comfort-aware rerouting alerts
- Live comfort HUD during navigation
- Journey history
- Pre-departure comfort forecast
- Personalized comfort profiles

### Planned post-launch Pro features
- Round-trip routing with comfort preference
- Route builder with comfort scoring + detour suggestions
- Saved routes with comfort history
- Designated trail discovery by comfort/shade %
- Real-time trail conditions (computed, not user-reported)
- Tour planning with per-segment comfort scores
- Comfort-optimized time-of-day recommendations
- Historical comfort trend layer

---

## 6. Shade Architecture

Shade is BrightMaps' visual and functional signature. It appears everywhere.

### 6.1 Data sources
- **Tree canopy:** NLCD raster data (6 regional GeoTIFFs from mrlc.gov) — not yet downloaded as of sprint start
- **Building shadows:** NREL Solar Position Algorithm (SPA) + building footprints from PostGIS — scoped for v1
- **Combined shade layer:** Tree canopy + building shadow merged into a single coverage value per path segment

### 6.2 Route line color coding
| Shade type | Color |
|---|---|
| Tree shade | Green |
| Building shade | Amber |
| Combined (tree + building) | Teal |
| Exposed (no shade) | Pale yellow |

### 6.3 Shade UX features (build list)
- Shade timeline strip on route detail screen
- Pre-walk shade forecast card
- Live shade HUD during navigation
- Shade-aware turn instructions (e.g., "Turn left to stay in shade for 3 more minutes")
- Post-trip shade summary (shareable card)
- Shade seek mode (prioritize shade above all else)
- Shade forecast widget (WidgetKit)
- Canopy walk badge tiers: Bronze / Silver / Gold
- Time-of-day shade scrubber on map
- Building vs. tree shade differentiation in UI

### 6.4 The shade strip
The animated shade visualization is BrightMaps' visual signature. It appears on:
- Dynamic Island (compact + expanded)
- Lock Screen Live Activity
- StandBy mode
- WidgetKit home screen widgets
All powered by `BrightMapsActivityAttributes`, updated via ActivityKit push every 60s.

---

## 7. Route Classification & Badges

BrightMaps uses a **12-badge route classification system**. Each route can earn one or more badges based on its characteristics (shade percentage, surface quality, comfort score, trail type, etc.).

Badges are computed server-side and returned with the route payload. The iOS app displays them but never computes them.

**Canopy walk badge tiers** (shade-specific sub-system):
- Bronze: routes with ≥30% shade coverage
- Silver: routes with ≥60% shade coverage
- Gold: routes with ≥85% shade coverage

---

## 8. Map Layers

### Free tier layers
- Shade overlay (current + time-averaged)
- Trail/path discovery layer

### Pro tier layers
- Urban heat island layer (NOAA LST + existing PostGIS data)
- Air quality spatial layer (OpenAQ interpolation)
- Comfort score layer (full CPCS at street level)
- Pollen layer
- Noise layer
- Surface quality layer
- Rest stop density layer
- Flood risk layer (FEMA data)
- Historical comfort trend layer

### Map layer toggle UI
- Panel-based toggle (not a settings screen)
- Free: shade + trail toggles
- Pro: all layers with individual toggles

---

## 9. PostGIS Data Pipeline

### Schema (key tables)
- `ways` — OSM way geometries with road stress classification
- `buildings` — building footprints (used for shadow geometry)
- `parks` — park polygons
- `canopy` — tree canopy raster (NLCD, to be ingested)
- `cities` — launch city bounding boxes and metadata

### City ingest status
| City | Status |
|---|---|
| Atlanta, GA | ✅ Complete (130k ways, 235k buildings, 513 parks) |
| Miami, FL | 🔄 In progress (Supabase disk issue resolved — upgraded to Small compute, 32GB) |
| Remaining 23 | 🔄 Queued |

### Migration tooling
- Alembic for schema migrations
- async SQLAlchemy + asyncpg for all DB access
- Supabase hosts the PostGIS instance
- Upstash hosts Redis for caching

---

## 10. Walking/Biking Forecast API Contract

```
GET /v1/forecast/walking
Authorization: Bearer <token>

Response: WalkingForecastPayload
```

### Swift data models
```swift
struct WalkingForecastPayload: Codable {
    let heroCard: HeroComfortCard
    let hourlyForecast: [HourForecast]
    let bestWindows: [BestWindow]
    let sevenDayOutlook: [DayOutlook]
    let smartAlerts: [SmartAlert]
}

struct HourForecast: Codable {
    let hour: Date
    let cpcsScore: Int
    let cpcsLabel: String
    let dominantFactor: String  // e.g., "High UV index"
    let shadeAvailability: String
    let modeScores: ModeScores  // walk vs bike
}
```

---

## 11. Performance Rules

These were established in a previous performance audit. Always maintain them.

1. **Progressive route preview** — show partial route while full computation completes
2. **Swift actor-based request deduplication** — never fire duplicate in-flight requests
3. **Search debouncing + cancellation** — 300ms debounce, cancel previous task on new input
4. **Map layer lazy loading** — don't load all layers at once; load on toggle
5. **Live Activity HUD throttling** — don't update more than once per 60s
6. **Environment data consolidation** — batch all environmental API calls into a single backend request
7. **Route card metric precomputation** — compute display metrics at route-build time, not at render time
8. **Polyline tap hit-testing** — use expanded hit areas (not pixel-perfect) for route line taps
9. **Backend streaming response architecture** — stream route data progressively, don't wait for full computation

---

## 12. Routing Architecture

- **Primary routing engine:** Google Routes API
- **Mode:** Walk and bike, with first/last mile enrichment
- **Comfort overlay:** CPCS applied per segment after base route is computed
- **Shade routing:** PostGIS spatial queries against canopy + building shadow layers
- **Multi-modal:** Google Routes API handles transit, BrightMaps enriches walk/bike legs
- **Rest stops:** Google Places `restroom: true` (primary) + OSM `amenity=toilets` (fallback via PostGIS)

---

## 13. Explore & Discovery Features (Planned)

### Explore mode
- Comfort layer rendered underneath route suggestions
- Route overlay with CPCS color coding
- No destination required — show comfortable paths in any direction

### Route builder
- User drags waypoints
- Live shade/comfort feedback updates as waypoints move
- Detour suggestions to improve comfort score

### Pinned destination
- Low-effort, high-priority for launch
- Shade path preview before navigating (show shade % before the user commits to a route)

### Wander mode (Comfort Corridor Discovery)
- User sets a time budget
- App shows all comfortable loops from current location
- No destination required

### Neighborhood comfort heat map
- Browse mode showing CPCS overlaid on the city grid
- V2.0 target

---

## 14. Branding & Design System

| Element | Value |
|---|---|
| Primary display font | Fraunces |
| Primary UI font | Plus Jakarta Sans |
| Primary green (dark) | `#1C3A2B` |
| Primary green (brand) | `#1A6E3A` |
| Warm amber (primary) | `#D4A843` |
| Warm amber (dark) | `#BA7517` |
| Discord community role | "Shadies" |
| Instagram bio | "the shady side of the street, optimized. 🌳" |

---

## 15. Legal & Compliance

The following are already drafted and in place:
- Terms of Service (CCPA, GDPR, Apple App Store compliant)
- Privacy Policy (includes Apple Privacy Manifest, third-party disclosures)
- Navigation safety disclaimers
- IAP terms
- Account deletion flow

Business registration (Georgia LLC) and custom domain email are deferred until post-revenue.

---

## 16. Launch Blockers (Active Sprint)

7 hard blockers were identified in a pre-launch audit. All must be resolved before App Store submission.

> **Note to AI:** Before writing any new code, always ask whether it touches one of these blocker areas. Fixing blockers takes priority over building new features.

1. TBD — reference the blocker list in context if available
2. TBD
3. TBD
4. TBD
5. TBD
6. TBD
7. TBD

*(Populate this section from the audit doc before starting a coding session)*

---

## 17. Current Sprint Priorities (in order)

1. Resolve 7 hard launch blockers
2. Complete 25-city PostGIS ingest pipeline (Atlanta ✅, Miami 🔄, remaining 23 🔄)
3. Implement 12-badge route classification system
4. Finalize shade routing architecture (NLCD canopy raster + building shadow geometry)
5. Execute content/marketing playbook (TikTok, Instagram, X, Reddit, YouTube)
6. App Store submission

---

## 18. What's NOT in scope for v1

Do not build these unless explicitly asked:
- Email/password authentication
- Android version
- React Native or Flutter (the app is Swift/SwiftUI/MapKit, period)
- Web app or dashboard
- Social features (sharing routes with other users, follows, etc.)
- User-reported trail conditions (computed only)
- Neighborhood comfort heat map (v2.0)
- Comfort corridor discovery / wander mode (post-launch)
- Historical comfort trend layer (Pro, post-launch)

---

## 19. AI Assistant Rules for This Codebase

When working on BrightMaps, always follow these rules:

1. **Ask before adding dependencies.** The stack is intentional. Don't introduce a new Swift package or Python library without flagging it.
2. **Never bypass FeatureGate.swift.** All tier checks go through it. Period.
3. **Never send raw numbers to the UI.** Format everything server-side.
4. **Never call Overpass on the hot path.** PostGIS only for launch cities.
5. **Never call Google Places for free users.** Use MKLocalSearch.
6. **Respect the performance rules** in Section 11.
7. **Respect the data model contracts.** If you modify a Swift model that's used in a Live Activity or Widget, the change cascades to ActivityKit, WidgetKit, Dynamic Island, StandBy — check all surfaces.
8. **Alembic for all schema changes.** Never modify the database schema directly.
9. **When in doubt about a feature being Pro or free, ask.** Don't guess.
10. **Prioritize the 7 launch blockers** over any new feature work.
11. **Preserve the shade strip** as the visual signature — it appears on every widget surface and should never be removed or simplified without explicit instruction.
12. **Keep `BrightMapsActivityAttributes` as the single model** for all Live Activity surfaces.

---

## 20. File Structure Notes

*(Populate this section with actual file paths once the AI has read the codebase)*

Key files to locate and understand before making changes:
- `FeatureGate.swift` — subscription tier logic (DO NOT bypass)
- `BrightMapsActivityAttributes` — Live Activity model (all widget surfaces depend on this)
- `BrightMaps.storekit` — local StoreKit test configuration
- Alembic `migrations/` directory — all schema history
- FastAPI `main.py` / router files — backend entry points
- CPCS computation module — core scoring logic
- Badge classification module — 12-badge system

---

*End of context file. Update this document whenever a major architecture decision is made.*


curl -X POST https://brightmaps-backend-production.up.railway.app/api/routes/shaded \
  -H "Content-Type: application/json" \
  -d '{
    "origin": { "lat": 33.7490, "lng": -84.3880 },
    "destination": { "lat": 33.7600, "lng": -84.3790 },
    "mode": "walking"
  }'