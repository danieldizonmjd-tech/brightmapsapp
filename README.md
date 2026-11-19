# BrightMaps

**BrightMaps** is a **pedestrian intelligence platform** — not a navigation app. While Google Maps treats walking as slow driving, BrightMaps is built from the ground up around what people who move without a car actually experience: shade, terrain, surface quality, safety, weather, and environment. Routes are optimized for walking, cycling, and transit. There is no driving mode.

The platform combines a SwiftUI iOS app, a vanilla TypeScript web frontend, and a FastAPI backend that serves both the API and the web frontend from a single container.

## Stack

- iOS: SwiftUI + Google Maps iOS SDK (primary surface, App Store target)
- Frontend: vanilla TypeScript bundled with `esbuild`
- Backend: `FastAPI` + `uvicorn`
- Styling and assets: static files in `frontend/`

## Project structure

- `ios-native/` - SwiftUI iOS app (open `BrightMaps.xcworkspace`)
- `frontend/` - HTML, CSS, JavaScript, and built bundles
- `backend/` - FastAPI app, scorers (shade, surface, lighting, traffic-speed, safety, AQI), and route pipeline
- `data/` - project data files
- `SETUP_GUIDES/` - setup runbooks for Google Sign-In, shade routing, and external service configuration
- `build.mjs` - frontend build script
- `docs/superpowers/plans/` - implementation plans

## Setup guides

- [Google Sign-In Setup](SETUP_GUIDES/GOOGLE_SIGN_IN_SETUP.md)
- [Shade Routing Setup](SETUP_GUIDES/SHADE_ROUTING_SETUP.md)
- [Spatial Ingest Setup](SETUP_GUIDES/SPATIAL_INGEST_SETUP.md)

## Getting started

### Frontend build

```bash
npm install
npm run build
```

Use watch mode during development:

```bash
npm run watch
```

### Backend run

Create a virtual environment, install Python dependencies, and start the API server:

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
uvicorn backend.main:app --reload
```

Then open `http://127.0.0.1:8000` in your browser.

## Available routes

- `/` - main BrightMaps web interface
- `/health` - health check

## Database

The production backend requires PostgreSQL with PostGIS enabled. `DATABASE_URL`
must be set before the FastAPI app imports `backend.db`; the app intentionally
fails loudly if it is missing. Supabase PostgreSQL is the recommended hosted
database for production. Spatial ingest jobs also require `DATABASE_DIRECT_URL`,
which should point at the direct Supabase host rather than the pooler.

Schema changes are managed with Alembic:

```bash
alembic revision --autogenerate -m "description"
# Review the generated migration before applying it.
alembic upgrade head
```

Do not use SQLite for Phase 1 production app/auth/cache persistence. The
Phase 2 spatial pipeline also uses PostGIS for city layers. Overpass is used for
offline ingest only, with runtime PostGIS rollout controlled by
`USE_POSTGIS_LAYERS` and `POSTGIS_CITIES`.

## Notes

The frontend is served by the FastAPI app from the `frontend/` directory. Built assets are written to `frontend/dist/`.

## Native iOS wrapper

This repo can now be wrapped with Capacitor for an iOS handoff into Xcode.

1. Keep `frontend/js/runtime-config.js` empty for the normal web app.
   - The FastAPI-served web app still uses same-origin `/api/...`.
   - Native Capacitor builds inject their own runtime config at build time.
2. Install dependencies:

```bash
npm install
```

3. Build a Capacitor-friendly web bundle with a reachable backend origin:

```bash
BRIGHTMAPS_API_BASE_URL=https://brightmaps.example.com npm run build:native
```

4. Ensure the iOS project exists:

```bash
BRIGHTMAPS_API_BASE_URL=https://brightmaps.example.com npm run native:add:ios
```

5. Sync later web changes into the native shell:

```bash
BRIGHTMAPS_API_BASE_URL=https://brightmaps.example.com npm run native:sync:ios
```

6. On macOS, open the workspace in Xcode:

```bash
npm run native:open:ios
```

### Native notes

- The generated web assets live in `www/`.
- Capacitor expects local assets plus a reachable backend API, so native builds require `BRIGHTMAPS_API_BASE_URL` and inject it into `www/js/runtime-config.js`.
- The backend always appends `capacitor://localhost` to its CORS allowlist so the iOS wrapper still works even when `CORS_ORIGINS` is set in deployment.
- This handoff is intentionally iOS-only. If you add Android later, append the Android Capacitor origin (typically `https://localhost`) to the backend CORS allowlist too.
- Google/Firebase sign-in still uses the web SDK flow, so validate provider sign-in on a real device before shipping the native wrapper.
- Use HTTPS for the backend when testing on a physical iPhone. If you need plain HTTP during local LAN testing, add the required App Transport Security exception in Xcode.
