# BrightMaps — Secrets & Environment Configuration

No secret values live in source control. This documents every secret the app and
backend need and where each is provisioned. Everything below is a **founder
action** required before App Store submission.

## Backend (Railway environment variables)

| Variable | Purpose | Source |
|---|---|---|
| `DATABASE_URL` | Postgres + PostGIS (Supabase) | Supabase dashboard |
| `REDIS_URL` / `UPSTASH_REDIS_*` | L2 cache | Upstash dashboard |
| `NLCD_RASTER_PATH` | Tier-2 national canopy raster (https/R2 URL or mounted path) | Cloudflare R2 / volume |
| `BRIGHTMAPS_JWT_SECRET` | Signs backend account sessions; required on Railway | Generate with `openssl rand -hex 32` |
| `BRIGHTMAPS_ADMIN_API_KEY` | Protects usage/cost diagnostics | Generate with `openssl rand -hex 32` |
| `GOOGLE_MAPS_API_KEY` | Server-only Google provider key | Google Cloud Console; never expose publicly |
| `GOOGLE_AIR_QUALITY_API_KEY` | Optional server-only key restricted to Air Quality API; avoids incompatible restrictions on the general Maps key | Google Cloud Console |
| `GOOGLE_ELEVATION_API_KEY` | Optional server-only key restricted to Elevation API; avoids waiting on free-provider fallbacks | Google Cloud Console |
| `GOOGLE_WEATHER_API_KEY` | Optional server-only key restricted to Weather API; preferred for hyperlocal current conditions | Google Cloud Console |
| `GOOGLE_MAPS_BROWSER_KEY` | Optional website Maps JavaScript key | Google Cloud Console; restrict to BrightMaps HTTPS referrers |
| `APPLE_BUNDLE_ID` | StoreKit signed-transaction audience | `com.brightmaps.app` |
| `GOOGLE_WEB_CLIENT_ID` / `GOOGLE_WEB_CLIENT_SECRET` | Sign in with Google server auth-code exchange | Google Cloud Console → OAuth 2.0, **Web** client |
| `GOOGLE_OAUTH_REDIRECT_URI` | Google auth-code redirect (if used) | Google Cloud Console |

### Sign in with Apple revocation (App Store requires this for SIWA apps on delete)
| Variable | Purpose |
|---|---|
| `APPLE_CLIENT_ID` | The Services ID / bundle ID, e.g. `com.brightmaps.app` |
| `APPLE_TEAM_ID` | 10-character Apple Team ID |
| `APPLE_KEY_ID` | Key ID of the Sign in with Apple `.p8` key |
| `APPLE_PRIVATE_KEY` | Contents of the `.p8` private key (never commit the file) |
| `APPLE_REVOKE_CLIENT_SECRET` | Client-secret JWT (ES256) signed with the `.p8` key |

The iOS authorization-code flow sends Apple’s authorization code to the backend,
which stores the returned refresh token for revocation during account deletion.
Before submission, verify all `APPLE_*` variables above are present and run one
create-account/delete-account test with a sandbox Apple account.

## iOS (build-time / Info.plist)

| Key | Purpose | Notes |
|---|---|---|
| `GMSApiKey` (Info.plist) | Google Maps SDK tile loading | **Must be rotated + restricted** — see below |
| `GOOGLE_IOS_CLIENT_ID` | Sign in with Google (iOS client) | Google Cloud Console → OAuth 2.0, **iOS** client |
| `REVERSED_CLIENT_ID` (URL scheme) | Google Sign-In callback | Must match the iOS client ID reversed |

### ⚠️ Google Maps API key — required founder action
The iOS key currently sits in `Info.plist` (`GMSApiKey`) and is in git history.
iOS necessarily ships this client key, but it must be:
1. **Rotated** in Google Cloud Console (the committed key is compromised).
2. **Restricted** to the iOS bundle ID `com.brightmaps.app`.
3. **API-restricted** to exactly the APIs the current client calls: Maps SDK for
   iOS, Routes API, Places API (New), Elevation API, Air Quality API, and Pollen API.
4. Kept separate from `GOOGLE_MAPS_API_KEY` and `GOOGLE_MAPS_BROWSER_KEY`.

Moving the key to `.xcconfig` does not un-leak the historical value, so rotation
is the actual remediation.
