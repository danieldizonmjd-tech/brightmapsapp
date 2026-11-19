export const state = {
  config: null,
  token: null,
  user: null,
  access: null,

  map: null,
  start: null,
  end: null,
  pickTarget: null, // 'end'

  startMarker: null,
  endMarker: null,
  rippleAt: 0,

  routes: null,
  selectedRouteIdx: 0,
  routeLines: [],       // google.maps.Polyline instances for drawn routes
  activePulseLine: null, // pulse Polyline
  pulseTimer: null,

  shadowLayer: null,    // array of google.maps.Polygon for shadows
  bikeLayer: null,      // array of google.maps.Polyline for bike infra
  crimeCells: [],       // array of google.maps.Circle for crime heatmap

  layer: {
    shadows: false,
    crime: false,
    bike: false,
  },

  mapType: "streets",   // "streets" | "satellite"
  darkMode: false,

  mode: "pedestrian",
  modes: ["pedestrian"],
  includeTransit: false,
  refreshTimer: null,

  // Stops / waypoints
  stops: [],
  stopMarkers: [],

  // Places services
  autocomplete: null,
  places: null,
  placesService: null,  // google.maps.places.PlacesService
  poiOpen: false,

  // Weather
  weatherData: null,
  weatherTimer: null,

  // Recent searches
  recentSearches: [],

  // Local vibe
  localVibe: {
    open: false,
    loading: false,
    spotsLoading: false,
    pinned: false,
    lat: null,
    lng: null,
    label: "Current area",
    snapshot: null,
    recommendations: null,
    recommendationsKey: "",
    activeCategory: null,
    lastKey: "",
    lastLoadedAt: 0,
    mapIdleTimer: null,
  },

  // Navigation
  nav: {
    active: false,
    route: null,
    steps: [],
    currentStepIdx: 0,
    startTime: 0,
    totalDistM: 0,
    durationMin: 0,
    offRouteCount: 0,
    isRerouting: false,
    announceState: {},
    prevMapType: "roadmap",
    prevGestureHandling: "greedy",
    caloriesBurned: 0,
    watchId: null,
    userMarker: null,
    voiceMuted: false,
  },

  // Social features
  incidentMarkers: [],
  walkSession: null,
  walkWatchInterval: null,
  collections: [],
  savedHub: null,

  // Debounce + abort
  suggestTimer: null,
  suggestType: null,

  shadowDebounce: null,
  shadowAbort: null,
  shadowLastKey: null,

  crimeDebounce: null,
  crimeAbort: null,
  crimeLastKey: null,

  bikeDebounce: null,
  bikeAbort: null,
  bikeLastKey: null,
};

export const el = {};

function $id(id) {
  return document.getElementById(id);
}

export function initDomRefs() {
  el.map = $id("map");
  el.toast = $id("wm-toast");
  el.hud = $id("wm-hud");
  el.hudPill = $id("wm-hud-pill");
  el.setup = $id("wm-setup");
  el.setupAllow = $id("wm-setup-allow");
  el.setupSkip = $id("wm-setup-skip");
  el.setupTitle = $id("wm-setup-title");
  el.setupSub = $id("wm-setup-sub");
  el.setupStatus = $id("wm-setup-status");
  el.loading = $id("wm-loading");

  el.go = $id("wm-go");
  el.start = $id("wm-start");
  el.end = $id("wm-end");
  el.endEditor = $id("wm-end-editor");
  el.startClear = $id("wm-start-clear");
  el.endClear = $id("wm-end-clear");
  el.routeGo = $id("wm-route-go");
  el.suggest = $id("wm-suggest");
  el.swap = $id("wm-swap");
  el.pinStart = $id("wm-pin-start");
  el.pinEnd = $id("wm-pin-end");
  el.departLater = $id("wm-depart-later");
  el.departMenu = $id("wm-depart-menu");
  el.now = $id("wm-now");
  el.depart = $id("wm-depart");
  el.results = $id("wm-results");
  el.cards = $id("wm-cards");
  el.resultsClose = $id("wm-results-close");
  el.locate = $id("wm-locate");
  el.account = $id("wm-account");
  el.weatherText = $id("wm-weather-text");

  el.darkToggle = $id("wm-dark-toggle");

  // Apple Maps-style: route editor panel + edit button
  el.routeEditor = $id("wm-route-editor");
  el.routeEditorClose = $id("wm-route-editor-close");
  el.editRouteBtn = $id("wm-edit-route");
  el.editRouteFromResults = $id("wm-edit-route-from-results");
  el.searchCard = document.querySelector(".wm-search-card");

  // POI panel
  el.poiPanel = $id("wm-poi-panel");
  el.poiClose = $id("wm-poi-close");
  el.poiName = $id("wm-poi-name");
  el.poiCategory = $id("wm-poi-category");
  el.poiRating = $id("wm-poi-rating");
  el.poiAddress = $id("wm-poi-address");
  el.poiHours = $id("wm-poi-hours");
  el.poiPhotosScroll = $id("wm-poi-photos-scroll");
  el.poiActions = $id("wm-poi-actions");
  el.poiDirections = $id("wm-poi-directions");
  el.poiPhone = $id("wm-poi-phone");
  el.poiWebsite = $id("wm-poi-website");
  el.poiPrice = $id("wm-poi-price");
  el.poiStatus = $id("wm-poi-status");
  el.poiReviews = $id("wm-poi-reviews");

  // Weather panel
  el.weatherOrb = $id("wm-orb-weather");
  el.weatherPanel = $id("wm-weather-panel");
  el.localVibePeek = $id("wm-local-vibe-peek");
  el.localVibePeekTitle = $id("wm-local-vibe-peek-title");
  el.localVibePeekMeta = $id("wm-local-vibe-peek-meta");
  el.localVibePeekPills = $id("wm-local-vibe-peek-pills");
  el.localVibePanel = $id("wm-local-vibe");
  el.localVibeScrim = $id("wm-local-vibe-scrim");
  el.localVibeClose = $id("wm-local-vibe-close");
  el.localVibeSubtitle = $id("wm-local-vibe-subtitle");
  el.localVibeSearch = $id("wm-local-vibe-search");
  el.localVibeSuggest = $id("wm-local-vibe-suggest");
  el.localVibeFollow = $id("wm-local-vibe-follow");
  el.localVibeLocate = $id("wm-local-vibe-locate");
  el.localVibeStatus = $id("wm-local-vibe-status");
  el.localVibeBody = $id("wm-local-vibe-body");

  el.auth = $id("wm-auth");
  el.authCard = $id("wm-auth-card");
  el.authEmail = $id("wm-auth-email");
  el.authPass = $id("wm-auth-pass");
  el.authConfirmWrap = $id("wm-auth-confirm-wrap");
  el.authConfirm = $id("wm-auth-confirm");
  el.authPasswordPanel = $id("wm-auth-password-panel");
  el.authTitle = $id("wm-auth-title");
  el.authSub = $id("wm-auth-sub");
  el.authStatus = $id("wm-auth-status");
  el.authSubmitLabel = $id("wm-auth-submit-label");
  el.tabLogin = $id("wm-tab-login");
  el.tabRegister = $id("wm-tab-register");
  el.authGoogle = $id("wm-auth-google");
  el.authMicrosoft = $id("wm-auth-microsoft");
  el.authApple = $id("wm-auth-apple");
  el.authGuest = $id("wm-auth-guest");
  el.authLogout = $id("wm-auth-logout");

  el.billing = $id("wm-billing");
  el.billingCard = $id("wm-billing-card");
  el.billingName = $id("wm-billing-name");
  el.billingLast4 = $id("wm-billing-last4");
  el.billingStatus = $id("wm-billing-status");

  // Navigation overlay
  el.navOverlay = $id("wm-nav-overlay");
  el.navStop = $id("wm-nav-stop");
  el.navMute = $id("wm-nav-mute"); // null in new layout — handled gracefully
  el.navRecenter = $id("wm-nav-recenter");
  el.navReroute = $id("wm-nav-reroute");

  // Stops
  el.stopsContainer = $id("wm-stops-container");
  el.addStop = $id("wm-add-stop");

  // Carousel arrows
  el.carouselPrev = $id("wm-carousel-prev");
  el.carouselNext = $id("wm-carousel-next");

  // Safety reporting
  el.reportBtn = $id("wm-report-btn");
  el.reportModal = $id("wm-report-modal");
  el.safetyFeed = $id("wm-safety-feed");

  // Walk with me
  el.walkWithMeBtn = $id("wm-walkwithme-btn");
  el.walkWithMePanel = $id("wm-walkwithme-panel");

  // Collections
  el.collectionsPanel = $id("wm-collections-panel");

  // Ratings
  el.rateModal = $id("wm-rate-modal");
}
