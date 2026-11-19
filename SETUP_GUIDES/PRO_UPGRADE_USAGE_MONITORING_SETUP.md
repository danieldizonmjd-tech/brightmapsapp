# BrightMaps Pro Upgrade and Usage Monitoring Setup

Last updated: June 1, 2026

This guide explains how the BrightMaps Pro tier, StoreKit subscription products,
7-day trial, permanent free tier, and API usage monitoring fit together.

## What This Adds

BrightMaps now has three linked systems:

- `TrialManager`: starts and tracks the 7-day full Pro trial.
- `TierManager`: decides whether the current user has a paid entitlement.
- `FeatureGate`: treats paid users and active-trial users as Pro, otherwise free.
- Usage monitoring: records paid API calls on the backend and in DEBUG iOS
  builds so Google Places, AQI, weather, UV, and pollen costs are visible.

The app sends this header on backend requests:

```text
X-User-Tier: free
X-User-Tier: pro
X-Trial-Active: true
```

During the trial and after purchase, the effective tier is Pro. After the trial
expires without a subscription, users remain on the free tier permanently. Free
users use Apple-native search and geocoding. Pro users can use Google Places,
but calls are debounced, cached, field-masked, and tracked.

## Product IDs

The subscription paywall expects these StoreKit product IDs:

```text
Monthly: com.brightmaps.app.monthly.pro
Annual:  com.brightmaps.app.annual.pro
```

Note: the original `com.brightmaps.app.monthly`/`.annual` IDs were abandoned
after their subscription group got stuck in a stale "In Review" state in App
Store Connect with no way to resubmit. Product IDs can never be reused once
created, even if deleted, so this is a permanent rename — do not try to
recreate the old IDs.

Current business model:

```text
Trial:   7 days full Pro
Monthly: $4.99/month
Annual:  $39.99/year
Free:    Permanent free tier after trial if the user does not subscribe
```

Do not configure or submit the older lifetime product for this model. The
visible paywall, StoreKit products, App Store review metadata, and App Store
Connect pricing must all match the subscription model above.

## App Store Connect Setup

Do this when you are ready to test purchases with Sandbox/TestFlight and before
submitting the app for review.

1. Open App Store Connect.
2. Select the BrightMaps app.
3. Go to Features -> In-App Purchases and Subscriptions.
4. Create a subscription group. Use a new internal reference name (e.g.
   `BrightMaps Pro 2`) since the reference name must be unique and the
   original `BrightMaps Pro` group is stuck in review — the user-facing
   localized display name can and should still read "BrightMaps Pro" for
   every locale, since that's the only part subscribers ever see.

5. Create the monthly auto-renewable subscription:

```text
Reference name: BrightMaps Pro Monthly
Product ID:     com.brightmaps.app.monthly.pro
Duration:       1 month
Price:          $4.99
```

6. Create the annual auto-renewable subscription:

```text
Reference name: BrightMaps Pro Annual
Product ID:     com.brightmaps.app.annual.pro
Duration:       1 year
Price:          $39.99
```

7. Add a 7-day free introductory offer to each subscription if you want the
   App Store purchase sheet to show the real free trial.
8. Add display names, descriptions, review screenshots if Apple requests them,
   and make the products available in the territories you plan to launch.
9. Add the products to the app version's In-App Purchases section before
   submitting for review.

Apple product IDs cannot be edited after creation, so type them exactly.

## Local StoreKit Testing

For local development, create or sync a StoreKit configuration file:

1. In Xcode, choose File -> New -> File from Template.
2. Search for `StoreKit Configuration File`.
3. Either create a local file or sync it from App Store Connect.
4. Add the monthly and annual products above.
5. Open the scheme, then Run -> Options -> StoreKit Configuration, and select
   the `.storekit` file.

This lets StoreKit return products without waiting on App Store Connect sandbox
propagation.

## Can BrightMaps Link to a Web Payment Portal?

For Pro access to digital app features, the safest App Review path is StoreKit
In-App Purchase. Apple has external purchase link entitlements and United States
guideline allowances, but they are policy-sensitive and require careful setup.

Use StoreKit first for beta review and launch unless you have a specific legal
and App Review strategy for external payments. A web payment flow can create
review risk if it is used to unlock digital features consumed inside the iOS app
without following Apple's current external purchase rules.

Official Apple references:

- App Review Guidelines, especially 3.1.1:
  https://developer.apple.com/app-store/review/guidelines/
- Offer auto-renewable subscriptions:
  https://developer.apple.com/help/app-store-connect/manage-subscriptions/offer-auto-renewable-subscriptions
- StoreKit testing in Xcode:
  https://developer.apple.com/documentation/xcode/setting-up-storekit-testing-in-xcode/

## Testing Tier Behavior

In DEBUG builds, use the developer overrides:

```swift
TierManager.developerOverride = .free
TierManager.developerOverride = .paid
TierManager.developerOverride = nil
```

Use `.free` with `TrialManager.simulatedDaysElapsed = 8` to test the permanent
free tier after trial expiry. Use `.paid` to verify Google Places autocomplete,
place details, Pro routing gates, and Pro UI. Use `nil` to test the real
StoreKit entitlement.

## Backend Monitoring Endpoints

After deploying the backend, these endpoints expose cost monitoring:

```text
GET /admin/usage/today
GET /admin/usage/history
GET /admin/usage/summary/week
GET /admin/usage/alert/check
```

There is also a legacy compatibility endpoint:

```text
GET /admin/usage
```

The tracker is in-memory by default. It resets when the server restarts. That is
good enough for catching development and TestFlight regressions, but production
should eventually persist these events to SQLite or your existing analytics
store.

## iOS Debug Monitoring

DEBUG builds include an on-device usage HUD. Long-press the BrightMaps logo on
the map to reveal it. The HUD shows:

- Paid API calls made this session.
- Free Apple-native calls.
- Estimated session cost.
- Cache hits.

This is developer-facing only and is wrapped in `#if DEBUG`.

## Release Checklist

Before App Store beta review:

- App Store Connect has the exact StoreKit product IDs in this guide.
- The products are attached to the submitted app version.
- The app's paywall copy matches the product type and price.
- Sandbox purchase and restore both work.
- Free users can open the map, search with Apple-native results, and calculate
  basic comfort routes without Google Places calls.
- Paid users can use Google Places-powered search and Pro-only surfaces.
- `/admin/usage/today` shows calls while testing.
- DEBUG-only overrides and usage HUD do not appear in Release builds.
