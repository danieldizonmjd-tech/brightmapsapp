/**
 * app.js — Entry point for Insite WalkMaps
 * Assembles the App object from ES module mixins.
 */

import { AuthMixin }       from './auth.js';
import { MapCoreMixin }    from './map-core.js';
import { GeocodingMixin }  from './geocoding.js';
import { RoutingMixin }    from './routing.js';
import { NavigationMixin } from './navigation.js';
import { LayersMixin }     from './layers.js';
import { PlacesMixin }     from './places.js';
import { UIMixin }         from './ui.js';
import { OnboardingMixin } from './onboarding.js';

const App = {
    // ── State ─────────────────────────────────────────────────
    map: null,
    startMarker: null,
    endMarker: null,
    startCoords: null,
    endCoords: null,
    routeLayers: [],
    shadowLayer: null,
    bikeInfraLayer: null,
    crimeHeatmapLayer: null,
    crimeMarkersLayer: null,
    transitMarkers: [],
    transitRouteLine: null,
    selectedRouteIndex: 0,
    currentRoutes: null,
    clickMode: 'start',
    geocodeTimeout: null,
    activeGeoInput: null,
    navWatchId: null,
    userMarker: null,
    autocompleteService: null,
    placesService: null,
    placeInfoWindow: null,
    geocoder: null,
    navSteps: [],
    navCurrentStepIndex: 0,
    navPreviousMapType: 'roadmap',
    nearbyPlaceMarkers: null,
    transitNetworkLayer: null,
    trailsLayer: null,
    avoidAreasLayer: null,
    mapPickTarget: null,
    _weatherLoaded: false,
    _isFindingRoute: false,
    _routeRefreshTimer: null,
    savedPlaces: {},
    recentTrips: [],
    authToken: null,
    currentUser: null,
    billingAccess: null,
    authMode: 'signin',

    async init() {
        try {
            const res = await fetch('/api/config');
            const data = await res.json();
            if (data.google_maps_api_key) {
                await this._loadGoogleMapsAPI(data.google_maps_api_key);
            }
        } catch (e) { console.error('Error loading config', e); }

        this._initMap();
        this._initMarkers();
        this._initInputs();
        this._initFindRouteBtn();
        this._initSearchConvenience();
        this._initAuthUI();
        Controls.init();
        this._initNearbyChips();
        this._initThemeToggle();
        this._setStartEditingLock(true);
        document.getElementById('close-place-btn')?.addEventListener('click', () => {
            this._closePlaceSheet?.();
        });

        this._loadSavedPlaces();
        this._loadRecentTrips();
        this._renderRecentTrips();
        await this._restoreSession();
        this._setDefaultStartFromUserLocation();
        setTimeout(() => this._loadWeather(), 2000);
        setTimeout(() => this.startOnboarding(), 3000);
    },

};

// ── Merge all mixins onto App ─────────────────────────────
Object.assign(
    App,
    AuthMixin,
    MapCoreMixin,
    GeocodingMixin,
    RoutingMixin,
    NavigationMixin,
    LayersMixin,
    PlacesMixin,
    UIMixin,
    OnboardingMixin,
);

// ── Initialize ────────────────────────────────────────────
window.App = App;
document.addEventListener('DOMContentLoaded', () => {
    // Patch lucide.createIcons with a RAF-debounced version so that
    // rapid successive calls (14 across all mixins) coalesce into one
    // DOM walk per animation frame instead of 14 separate full-tree scans.
    const _patchLucide = () => {
        if (!window.lucide) return;
        const orig = lucide.createIcons.bind(lucide);
        let rafId = null;
        lucide.createIcons = (opts) => {
            if (rafId) return;
            rafId = requestAnimationFrame(() => { rafId = null; orig(opts); });
        };
    };
    _patchLucide();
    // If Lucide script hasn't loaded yet (deferred), patch once it does
    if (!window.lucide) {
        const s = document.querySelector('script[src*="lucide"]');
        if (s) s.addEventListener('load', _patchLucide, { once: true });
    }

    App.init();
});

