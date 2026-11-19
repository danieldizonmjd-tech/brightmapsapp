# BrightMaps — Railway Production Deployment Guide

## Overview

The BrightMaps backend is a FastAPI + uvicorn app that handles shade routing, safety scoring, and map overlays. It is deployed as a single Docker container on Railway. The frontend (iOS app) talks to this backend over HTTPS.

---

## Prerequisites

- A Railway account at [railway.app](https://railway.app)
- Railway CLI installed: `npm install -g @railway/cli`
- A PostgreSQL database with PostGIS enabled. Supabase PostgreSQL is the recommended production database.
- Your Firebase service account JSON (download from Firebase Console → Project Settings → Service Accounts → Generate new private key)
- All API keys listed below

---

## Step 1 — Install Railway CLI and log in

```bash
npm install -g @railway/cli
railway login
```

---

## Step 2 — Create a Railway project

```bash
cd "Insite Maps"
railway init
# → Select "Empty project"
# → Name it: brightmaps-backend
```

If you already have a project on railway.app, link to it instead:

```bash
railway link
```

---

## Step 3 — Set environment variables

Set every variable below in the Railway dashboard (**Project → Variables**) or via CLI. **Do not commit these to git.**

### Required — core

| Variable | Description | Example |
|---|---|---|
| `DATABASE_URL` | Runtime PostgreSQL connection string for the FastAPI app. This may use the Supabase pooler for read-heavy API traffic. Required; the backend fails on startup if missing. | `postgresql://postgres:...@aws-...pooler.supabase.com:5432/postgres?sslmode=require` |
| `DATABASE_DIRECT_URL` | Direct Supabase PostgreSQL connection for bulk ingest jobs. Use port `5432` and direct host `db.vklmlnamqyfglcjqdeis.supabase.co`, not the pooler. Required for spatial ingest writes. | `postgresql://postgres:...@db.vklmlnamqyfglcjqdeis.supabase.co:5432/postgres?sslmode=require` |
| `USE_POSTGIS_LAYERS` | Enables runtime reads from ingested PostGIS spatial layers. Keep `false` until city ingest is verified. | `false` |
| `POSTGIS_CITIES` | Comma-separated city slugs allowed to use PostGIS layers. Empty means all cities use fallback paths. | `atlanta,phoenix` |
| `GOOGLE_MAPS_API_KEY` | Server-only Google key for Directions, Places, Elevation, Air Quality, and Pollen | `AIza...` |
| `GOOGLE_MAPS_BROWSER_KEY` | Separate browser key for the optional web map; restrict to BrightMaps HTTPS referrers and Maps JavaScript API | `AIza...` |
| `BRIGHTMAPS_JWT_SECRET` | Required production session-signing secret | output of `openssl rand -hex 32` |
| `BRIGHTMAPS_ADMIN_API_KEY` | Protects `/admin` usage and cost diagnostics | output of `openssl rand -hex 32` |
| `APPLE_BUNDLE_ID` | StoreKit signed-transaction bundle ID | `com.brightmaps.app` |
| `FIREBASE_PROJECT_ID` | Firebase project ID | `brightmaps-prod` |
| `FIREBASE_WEB_API_KEY` | Firebase web API key (from Project Settings → General) | `AIza...` |
| `FIREBASE_AUTH_DOMAIN` | Firebase auth domain | `brightmaps-prod.firebaseapp.com` |
| `FIREBASE_APP_ID` | Firebase app ID | `1:123456:web:abc123` |
| `FIREBASE_SERVICE_ACCOUNT_JSON` | **Full JSON string** of the service account key file (paste contents, not file path) | `{"type":"service_account","project_id":"..."}` |

> **Firebase service account:** Open the downloaded JSON file, copy the entire contents, and paste as the value. Railway stores it safely as a secret. The backend reads this via `FIREBASE_SERVICE_ACCOUNT_JSON` — the code handles both env-var JSON and file path automatically.

### Required — APIs

| Variable | Description |
|---|---|
| `MARTA_API_KEY` | MARTA (Atlanta transit) real-time API key — get from [itsmarta.com/developer](https://www.itsmarta.com/developer-reg-tos.aspx) |
| `FBI_API_KEY` | FBI Crime Data API key — get free at [api.usa.gov](https://api.usa.gov/signup/) |

### Required — CORS

| Variable | Description | Example |
|---|---|---|
| `CORS_ORIGINS` | Comma-separated list of allowed frontend origins | `https://yourdomain.com,https://app.brightmaps.io` |

> `capacitor://localhost` is always included automatically — no need to add it here.

### Optional — tuning

| Variable | Default | Description |
|---|---|---|
| `WALKMAPS_ENABLE_DEV_BYPASS` | `0` | Set to `1` only in staging — allows `Bearer dev-bypass` auth header |
| `ROUTE_CACHE_TTL` | `90` | Route cache TTL in seconds |
| `PORT` | injected by Railway | Do not set manually — Railway sets this |

### Setting via CLI (fastest)

```bash
railway variables set GOOGLE_MAPS_API_KEY="AIza..."
railway variables set GOOGLE_MAPS_BROWSER_KEY="AIza..."
railway variables set BRIGHTMAPS_JWT_SECRET="$(openssl rand -hex 32)"
railway variables set BRIGHTMAPS_ADMIN_API_KEY="$(openssl rand -hex 32)"
railway variables set APPLE_BUNDLE_ID="com.brightmaps.app"
railway variables set DATABASE_URL="postgresql://postgres:...@aws-...pooler.supabase.com:5432/postgres?sslmode=require"
railway variables set DATABASE_DIRECT_URL="postgresql://postgres:...@db.vklmlnamqyfglcjqdeis.supabase.co:5432/postgres?sslmode=require"
railway variables set FIREBASE_PROJECT_ID="brightmaps-prod"
railway variables set FIREBASE_WEB_API_KEY="AIza..."
railway variables set FIREBASE_AUTH_DOMAIN="brightmaps-prod.firebaseapp.com"
railway variables set FIREBASE_APP_ID="1:123456:web:abc123"
railway variables set MARTA_API_KEY="your-marta-key"
railway variables set FBI_API_KEY="your-fbi-key"
railway variables set CORS_ORIGINS="https://yourdomain.com"

# Paste the entire Firebase service account JSON as one quoted string:
railway variables set FIREBASE_SERVICE_ACCOUNT_JSON='{"type":"service_account","project_id":"brightmaps-prod","private_key_id":"...","private_key":"-----BEGIN RSA PRIVATE KEY-----\n...\n-----END RSA PRIVATE KEY-----\n","client_email":"firebase-adminsdk-xxx@brightmaps-prod.iam.gserviceaccount.com","client_id":"...","auth_uri":"https://accounts.google.com/o/oauth2/auth","token_uri":"https://oauth2.googleapis.com/token","auth_provider_x509_cert_url":"https://www.googleapis.com/oauth2/v1/certs","client_x509_cert_url":"..."}'
```

---

## Step 4 — Deploy

```bash
railway up
```

Railway will:
1. Detect the `Dockerfile` and `railway.toml` in the repo root
2. Build the Docker image (python:3.11-slim + shapely + all pip deps)
3. Deploy and expose a public HTTPS URL like `https://brightmaps-backend-production.up.railway.app`

**Watch the build logs:**
```bash
railway logs
```

**Verify the service is healthy:**
```bash
curl https://brightmaps-backend-production.up.railway.app/health
# Expected: {"status":"ok"}
```

---

## Step 5 — Point your iOS app at the production backend

### For local web testing

Add to your `.env` (never commit this):
```
BRIGHTMAPS_API_BASE_URL=https://brightmaps-backend-production.up.railway.app
```

### For the iOS native app (Capacitor)

Rebuild with the production URL:

```bash
BRIGHTMAPS_API_BASE_URL=https://brightmaps-backend-production.up.railway.app npm run build:native
npx cap sync ios
```

Then open Xcode and rebuild for device.

---

## Step 6 — Custom domain (optional)

In the Railway dashboard → your service → **Settings → Networking → Custom Domain**, add your domain (e.g., `api.brightmaps.io`). Update `CORS_ORIGINS` and `BRIGHTMAPS_API_BASE_URL` to match.

---

## Ongoing operations

### Redeploy after a code change

```bash
git push origin main
railway up
```

Or enable **automatic deploys from GitHub** in Railway dashboard → project → **Settings → Source Repo**.

### View live logs

```bash
railway logs --tail
```

### Check service status

```bash
railway status
```

### Open Railway dashboard

```bash
railway open
```

---

## Architecture notes

- **Single container** serves both the API and static frontend files. For production scale, consider splitting frontend to a CDN (Cloudflare Pages, Vercel).
- **In-memory caches** (TTLCache) warm up after first requests. Shadow calculations and route scoring cache for 90–300 seconds — cold start after a deploy may be ~2–3× slower for the first request.
- **Shadow geometry** (pysolar + shapely) is CPU-intensive. Railway Hobby plan (1 vCPU, 512 MB RAM) is enough for light traffic. For launch, consider the Pro plan ($20/mo, 8 GB RAM) to handle concurrent routing requests.
- **OSM Overpass** is an offline ingest source for spatial data. Runtime layer
  reads should come from PostGIS after each city is ingested and verified.

---

## Dockerfile summary

The `Dockerfile` in the repo root:
- Base: `python:3.11-slim`
- Installs `gcc` and `libgeos-dev` (required by shapely)
- Installs all Python deps from `requirements.txt`
- Copies `backend/` and `data/` directories
- Runs `uvicorn backend.main:app --host 0.0.0.0 --port $PORT`

The `.dockerignore` excludes: `node_modules/`, `ios/`, `ios-native/`, `frontend/`, `.env`, and all Firebase credential files — keeping the image small and secure.

---

## Troubleshooting

| Symptom | Fix |
|---|---|
| `{"status":"error","message":"Firebase not initialized"}` | Check `FIREBASE_SERVICE_ACCOUNT_JSON` is set and is valid JSON |
| `/api/routes/shaded` returns 500 | Check `GOOGLE_MAPS_API_KEY` has Directions API enabled |
| CORS errors in browser | Add your frontend origin to `CORS_ORIGINS` |
| Healthcheck failing, deploy loops | Check `railway logs` for Python import errors — usually a missing env var |
| Shadow calculation very slow | Confirm the city has ingested PostGIS data and is listed in `POSTGIS_CITIES`; fallback paths may still make runtime Overpass calls for non-enabled cities. |
| `libgeos` errors in build | Already handled in Dockerfile — if it still fails, check the `apt-get install libgeos-dev` step in build logs |
