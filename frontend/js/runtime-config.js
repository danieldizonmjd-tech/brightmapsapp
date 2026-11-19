// Detect if we are running inside a Capacitor native shell (capacitor://localhost or file://)
// In that case the backend is not available at 127.0.0.1.
(function () {
  const isCapacitor =
    window.location.protocol === "capacitor:" ||
    window.location.protocol === "ionic:" ||
    window.location.protocol === "file:" ||
    (typeof window.Capacitor !== "undefined" && window.Capacitor.isNativePlatform?.());

  window.BRIGHTMAPS_RUNTIME = Object.assign(
    {
      appMode: isCapacitor ? "capacitor" : "web",
      // In Capacitor mode, point to the Mac's local backend via the LAN-visible
      // loopback address so the Simulator/device can reach it.
      apiBaseUrl: isCapacitor ? "http://localhost:8000" : "http://127.0.0.1:8000",
      // Map provider — set from /api/config; "google" when API key is available.
      mapProvider: "google",
      // Google Maps API key — loaded from /api/config at runtime.
      googleMapsApiKey: "",
    },
    window.BRIGHTMAPS_RUNTIME || {},
  );
})();

