# BrightMaps Google Sign-In Setup

Last updated: May 28, 2026

This guide explains how to finish Google Sign-In for the native iOS BrightMaps
v2 app and the FastAPI backend.

The code is already wired to use Google's server auth code flow:

- iOS gets a Google server auth code.
- iOS sends that code to the BrightMaps backend.
- Backend exchanges the code with Google.
- Backend verifies the Google ID token.
- Backend creates or finds the BrightMaps user.
- Backend returns BrightMaps access and refresh tokens.

Do not put the Google web client secret in Xcode. It belongs only on the
backend.

## What You Need

You need two OAuth clients from Google Cloud:

1. iOS OAuth client
   - Used by the BrightMaps iOS app.
   - Requires the iOS bundle ID.
   - Gives you `GID_CLIENT_ID` and `GID_REVERSED_CLIENT_ID`.

2. Web OAuth client
   - Used by the backend.
   - Gives you `GID_SERVER_CLIENT_ID`, `GOOGLE_WEB_CLIENT_ID`, and
     `GOOGLE_WEB_CLIENT_SECRET`.

Current BrightMaps iOS bundle ID:

```text
com.brightmaps.app
```

Current Apple team ID in the Xcode project:

```text
9C3C5TJ9VK
```

## Step 1: Open Google Cloud

Go to:

```text
https://console.cloud.google.com/
```

Select the Google Cloud project you want BrightMaps to use. The existing repo
references this Firebase/Google project:

```text
insite-walkmaps
```

Use that project unless you intentionally created a new BrightMaps-specific
project.

## Step 2: Configure OAuth Branding

In Google Cloud, go to:

```text
Google Auth Platform -> Branding
```

or:

```text
APIs & Services -> OAuth consent screen
```

Use these values:

```text
App name: BrightMaps
User type: External
Support email: your email
Developer contact email: your email
```

Scopes:

```text
openid
email
profile
```

Do not request more scopes unless the app actually needs them.

## Step 3: Add Domains

Google asks for app domains and authorized domains. Use a real domain you own,
not the iOS bundle ID.

Example:

```text
App home page:      https://brightmaps.app
Privacy policy:    https://brightmaps.app/privacy
Terms of service:  https://brightmaps.app/terms
Authorized domain: brightmaps.app
```

If your real domain is different, use that instead.

Rules:

- Authorized domain is only the root domain, without `https://`.
- Homepage, privacy, and terms are full URLs.
- Do not enter `com.brightmaps.app`.
- Do not enter the reversed Google client ID.

Good:

```text
brightmaps.app
```

Bad:

```text
https://brightmaps.app/privacy
com.brightmaps.app
com.googleusercontent.apps.1234567890-example
```

If Google asks you to verify the domain, go to Google Search Console, add a
Domain property, then add the DNS TXT record Google gives you at your domain
registrar.

While testing, keep the OAuth app in Testing mode and add your own Google
account as a test user.

## Step 4: Create The iOS OAuth Client

In Google Cloud, go to:

```text
Google Auth Platform -> Clients -> Create client
```

or:

```text
APIs & Services -> Credentials -> Create Credentials -> OAuth client ID
```

Create an iOS client:

```text
Application type: iOS
Name: BrightMaps iOS
Bundle ID: com.brightmaps.app
Team ID: 9C3C5TJ9VK
App Store ID: leave blank until the app is live
```

After creation, copy:

```text
iOS client ID        -> GID_CLIENT_ID
Reversed client ID   -> GID_REVERSED_CLIENT_ID
```

They usually look like this:

```text
GID_CLIENT_ID=1234567890-abc123.apps.googleusercontent.com
GID_REVERSED_CLIENT_ID=com.googleusercontent.apps.1234567890-abc123
```

## Step 5: Create The Web OAuth Client

Create another OAuth client:

```text
Application type: Web application
Name: BrightMaps Backend
```

For this server auth-code flow, the backend exchanges the code directly with
Google. If Google allows it, you can leave redirect URIs blank. If Google
requires a redirect URI, use your backend domain callback URL and set the same
value in `GOOGLE_OAUTH_REDIRECT_URI`.

Example production value:

```text
https://api.brightmaps.app/api/v1/auth/google/callback
```

The current backend endpoint does not receive a browser redirect at that path;
the value is only used if Google requires `redirect_uri` during token exchange.
Keep it blank unless you actually need it.

After creation, copy:

```text
Web client ID      -> GID_SERVER_CLIENT_ID
Web client ID      -> GOOGLE_WEB_CLIENT_ID
Web client secret  -> GOOGLE_WEB_CLIENT_SECRET
```

## Step 6: Set The iOS Values In Xcode

Open the workspace:

```bash
open "ios-native/BrightMaps.xcworkspace"
```

Do not open the `.xcodeproj` for normal work because CocoaPods dependencies are
linked through the workspace.

In Xcode:

1. Select the `BrightMaps v2` project.
2. Select the `BrightMaps v2` target.
3. Open `Build Settings`.
4. Press `+`.
5. Choose `Add User-Defined Setting`.
6. Add these settings for both Debug and Release:

```text
GID_CLIENT_ID = your iOS OAuth client ID
GID_SERVER_CLIENT_ID = your Web OAuth client ID
GID_REVERSED_CLIENT_ID = your reversed iOS client ID
```

These are consumed by:

```text
ios-native/BrightMaps/BrightMaps-v2-Info.plist
```

The plist already contains:

```text
GIDClientID
GIDServerClientID
CFBundleURLTypes / CFBundleURLSchemes
```

## Step 7: Set The Backend Environment Values

For local development, edit `.env`:

```env
GOOGLE_WEB_CLIENT_ID=your Web OAuth client ID
GOOGLE_WEB_CLIENT_SECRET=your Web OAuth client secret
GOOGLE_OAUTH_REDIRECT_URI=
BRIGHTMAPS_JWT_SECRET=your long random JWT secret
```

Generate a JWT secret:

```bash
openssl rand -hex 32
```

For production, add the same backend values in Railway:

```text
GOOGLE_WEB_CLIENT_ID
GOOGLE_WEB_CLIENT_SECRET
GOOGLE_OAUTH_REDIRECT_URI
BRIGHTMAPS_JWT_SECRET
```

Then redeploy the backend.

## Step 8: Test The Flow

Start with a Debug build.

1. Launch BrightMaps.
2. Tap `Upgrade`.
3. Tap `Continue with Google`.
4. Sign in with your Google test account.
5. Confirm the backend returns BrightMaps tokens.
6. Confirm the app continues into the Pro purchase or restore flow.

Useful backend endpoint:

```text
POST /api/v1/auth/google
```

Expected request body:

```json
{
  "server_auth_code": "code from Google",
  "device_id": "BrightMaps device UUID"
}
```

Expected response:

```json
{
  "access_token": "BrightMaps JWT",
  "refresh_token": "BrightMaps refresh token",
  "user_id": 123,
  "provider": "google",
  "email": "user@example.com",
  "display_name": "User Name",
  "is_pro": false
}
```

## Troubleshooting

### Google Sign-In needs your OAuth client IDs

The app cannot see valid `GID_CLIENT_ID` and `GID_SERVER_CLIENT_ID` values.
Check Xcode Build Settings for Debug and Release.

### Missing URL scheme

`GID_REVERSED_CLIENT_ID` is missing or wrong.

Use the reversed client ID from the iOS OAuth client, not the web client.

### Google did not return a server auth code

`GID_SERVER_CLIENT_ID` is missing, blank, or not the Web OAuth client ID.

### Backend says Google OAuth is not configured

The backend is missing:

```text
GOOGLE_WEB_CLIENT_ID
GOOGLE_WEB_CLIENT_SECRET
```

Set them locally in `.env` and in Railway for production.

### invalid_client

Usually one of these is wrong:

- `GOOGLE_WEB_CLIENT_ID`
- `GOOGLE_WEB_CLIENT_SECRET`
- `GID_SERVER_CLIENT_ID`

Make sure all three refer to the same Web OAuth client.

### Access blocked or app not verified

If OAuth is still in Testing mode, only Google accounts listed as test users can
sign in.

Add your email under:

```text
Google Auth Platform -> Audience -> Test users
```

### Domain errors

Authorized domains must be domains you own and verify.

Use:

```text
brightmaps.app
```

Do not use:

```text
https://brightmaps.app
com.brightmaps.app
```

## Final Checklist

- [ ] OAuth branding is configured.
- [ ] Authorized domain is verified.
- [ ] Test user email is added while in Testing mode.
- [ ] iOS OAuth client exists for `com.brightmaps.app`.
- [ ] Web OAuth client exists for the backend.
- [ ] Xcode has `GID_CLIENT_ID`.
- [ ] Xcode has `GID_SERVER_CLIENT_ID`.
- [ ] Xcode has `GID_REVERSED_CLIENT_ID`.
- [ ] Backend has `GOOGLE_WEB_CLIENT_ID`.
- [ ] Backend has `GOOGLE_WEB_CLIENT_SECRET`.
- [ ] Backend has `BRIGHTMAPS_JWT_SECRET`.
- [ ] Backend is redeployed after env changes.
- [ ] iOS app is rebuilt after Xcode setting changes.
