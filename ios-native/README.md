# BrightMaps — iOS Native

> "The city, on foot." — SwiftUI navigation app for pedestrians and cyclists.

## Stack

| Layer | Technology |
|---|---|
| Language | Swift 5.9+ |
| UI | SwiftUI (iOS 17+) |
| Map | Google Maps iOS SDK (`GoogleMaps` pod) |
| State | `AppState` — single `@MainActor ObservableObject` |
| Networking | `async/await` URLSession (stubbed in `BrightMapsAPI.swift`) |
| Persistence | `UserDefaults` / `@AppStorage` |
| Location | `CoreLocation` via `LocationManager` |
| Speech | `AVSpeechSynthesizer` (turn-by-turn) |
| Fonts | Fraunces + Plus Jakarta Sans |

---

## Setup

### 1. Install CocoaPods dependencies

```bash
cd "ios-native"
pod install
```

Open **BrightMaps.xcworkspace** (not .xcodeproj) in Xcode.

### 2. Add Google Maps API key

1. Create a key at [Google Cloud Console](https://console.cloud.google.com) with **Maps SDK for iOS** enabled.
2. In `BrightMapsApp.swift`, uncomment and fill in:
   ```swift
   GMSServices.provideAPIKey("YOUR_GOOGLE_MAPS_API_KEY")
   ```
3. Add the key to your `Info.plist` under `GMSApiKey` as a backup if needed.

### 3. Add Fonts

Download the font files and add them to the Xcode project under the `BrightMaps` target:

| Font family | Weights needed |
|---|---|
| [Fraunces](https://fonts.google.com/specimen/Fraunces) | Regular, SemiBold, Bold |
| [Plus Jakarta Sans](https://fonts.google.com/specimen/Plus+Jakarta+Sans) | Regular, Medium, SemiBold, Bold |

After adding them, list each `.ttf` under `Fonts provided by application` in `Info.plist`.

### 4. Required Info.plist keys

```xml
<key>NSLocationWhenInUseUsageDescription</key>
<string>BrightMaps uses your location to show nearby routes and real-time conditions.</string>

<key>NSLocationAlwaysAndWhenInUseUsageDescription</key>
<string>BrightMaps uses your location for turn-by-turn navigation.</string>

<key>NSSpeechRecognitionUsageDescription</key>
<string>BrightMaps speaks turn-by-turn instructions.</string>
```

---

## Project Structure

```
BrightMaps/
├── BrightMapsApp.swift          # @main entry point
├── AppState.swift               # Central ObservableObject
├── LocationManager.swift        # CLLocationManager wrapper
├── NavigationSimulator.swift    # Step simulator + TTS + haptics
├── BrightMapsAPI.swift          # Network layer (stubbed)
├── BrightMapsMapView.swift      # UIViewRepresentable (GoogleMaps)
├── MapStyle.swift               # Custom map JSON style
│
├── Models/
│   ├── Place.swift
│   ├── Route.swift
│   ├── RouteStep.swift
│   ├── EnvironmentConditions.swift
│   └── SavedPlace.swift
│
├── Views/
│   ├── HomeView.swift           # Main container + map
│   ├── HomeSheetContentView.swift
│   ├── SearchOverlayView.swift
│   ├── BottomSheetView.swift    # Draggable sheet (3 detents)
│   ├── RoutePreviewView.swift
│   ├── ActiveNavigationView.swift
│   ├── PlaceDetailView.swift
│   ├── SettingsView.swift
│   ├── OnboardingView.swift
│   └── ArrivalView.swift
│
├── Components/
│   ├── RouteOptionCard.swift
│   ├── EnvironmentBadge.swift
│   ├── SearchResultRow.swift
│   ├── TurnInstructionCard.swift
│   ├── MapControlButton.swift
│   ├── ScoreBar.swift
│   └── PlaceCategoryIcon.swift
│
└── Extensions/
    ├── Color+BrightMaps.swift   # Brand palette + Spacing + Radius
    ├── Font+BrightMaps.swift    # Typography + FontLoader
    ├── View+CardStyle.swift     # .cardStyle() / .floatStyle() / .sheetStyle()
    └── CLLocationCoordinate2D+Ext.swift
```

---

## Replacing Stubs with Real APIs

All stub implementations are in `BrightMapsAPI.swift`. Each function has a `// MARK: Integration:` comment explaining the real endpoint and data mapping needed:

| Function | Real API |
|---|---|
| `fetchRoutes` | Google Maps Directions API (`/maps/api/directions/json`) |
| `autocomplete` | Google Places Autocomplete API |
| `fetchPlaceDetail` | Google Places Details API |
| `fetchEnvironment` | AirNow (AQI) + Solcast (shade) + custom noise model |

---

## Design System

| Token | Value |
|---|---|
| `forestGreen` | `#1B4332` |
| `sageGreen` | `#8BAF6B` |
| `brightAmber` | `#E8A435` |
| `skyBlue` | `#5EACD3` |
| `warmIvory` | `#F8F4ED` |
| `Radius.md` | `16pt` |
| `Spacing.md` | `16pt` |

All colors, spacing, radius tokens are in `Extensions/Color+BrightMaps.swift`.  
Typography tokens are in `Extensions/Font+BrightMaps.swift`.
