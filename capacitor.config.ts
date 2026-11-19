import type { CapacitorConfig } from "@capacitor/cli";

const config: CapacitorConfig = {
  appId: "com.insite.brightmaps",
  appName: "BrightMaps",
  webDir: "www",
  server: {
    // Allow the WebView to load Google Maps JS API, tiles, places, directions,
    // plus fallback open-source services (Nominatim, OSRM, Overpass).
    allowNavigation: [
      "https://maps.googleapis.com/*",
      "https://maps.gstatic.com/*",
      "https://*.google.com/*",
      "https://*.googleapis.com/*",
      "https://*.gstatic.com/*",
      "https://nominatim.openstreetmap.org/*",
      "https://router.project-osrm.org/*",
      "https://overpass-api.de/*",
      "https://server.arcgisonline.com/*",
    ],
  },
  plugins: {
    SplashScreen: {
      launchShowDuration: 1500,
      backgroundColor: "#0f172a",
      showSpinner: false,
    },
    StatusBar: {
      style: "dark",
      backgroundColor: "#0f172a",
    },
  },
};

export default config;
