# BrightMaps Pro Feature Suite Testing

This guide covers the setup and DEBUG checks for the tier-gated Pro feature suite.

## Backend Environment

Set these in Railway or your local shell:

- `GOOGLE_POLLEN_API_KEY`: Google Pollen API key. If omitted, the backend falls back to `GOOGLE_MAPS_API_KEY`.
- `GOOGLE_MAPS_API_KEY`: still used by existing routing, transit, and fallback pollen config.
- `CORS_ORIGINS`: include your local web origins if testing browser routes.

After deployment, verify these routes exist:

- `/api/routes/calculate`
- `/api/routes/comfort-timeline`
- `/api/pollen/forecast`
- `/api/infrastructure/bike`
- `/api/infrastructure/pedestrian`
- `/api/infrastructure/comfort`
- `/api/routes/multimodal`
- `/admin/usage/today`

## Tier Headers

Every iOS backend request now sends:

- `X-User-Tier: pro` during a paid subscription or active trial
- `X-User-Tier: free` after the trial expires without Pro
- `X-Trial-Active: true` only during the 7-day trial
- `X-Device-ID: <uuid>` for guest/device requests

## App Group Entitlement

The widget bridge uses this existing App Group:

```xml
<key>com.apple.security.application-groups</key>
<array>
  <string>group.com.brightmaps.app</string>
</array>
```

This must be enabled on both the main app target and the widget extension target in Xcode:

`Signing & Capabilities` → `+ Capability` → `App Groups` → select `group.com.brightmaps.app`.

## DEBUG Tier Testing

Force free tier:

```swift
TierManager.developerOverride = .free
TrialManager.simulatedDaysElapsed = 8
```

Force active trial with N days elapsed:

```swift
TierManager.developerOverride = .free
TrialManager.simulatedDaysElapsed = N
TrialManager.shared.startTrialIfNeeded()
```

Force Pro:

```swift
TierManager.developerOverride = .paid
TrialManager.simulatedDaysElapsed = nil
```

Use real StoreKit entitlement:

```swift
TierManager.developerOverride = nil
TrialManager.simulatedDaysElapsed = nil
```

## Pollen Testing Without API Spend

Free-tier gate check:

```bash
curl "$BASE_URL/api/pollen/forecast?lat=33.749&lng=-84.388" \
  -H "X-User-Tier: free"
```

Expected: `{"error":"pro_required","feature":"pollenDisplay"}`.

For Pro UI parsing without spending API credits, temporarily omit `GOOGLE_POLLEN_API_KEY` locally. The endpoint returns a human-language unavailable state instead of calling Google.

## Infrastructure Layer Test Box

Atlanta small bounding box:

```bash
curl "$BASE_URL/api/infrastructure/bike?south=33.740&west=-84.395&north=33.755&east=-84.375" \
  -H "X-User-Tier: pro"
```

Free-tier gate check:

```bash
curl "$BASE_URL/api/infrastructure/bike?south=33.740&west=-84.395&north=33.755&east=-84.375" \
  -H "X-User-Tier: free"
```

Expected: `{"error":"pro_required","feature":"bikeInfrastructureLayer"}`.
