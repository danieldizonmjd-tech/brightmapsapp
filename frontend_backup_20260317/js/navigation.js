/**
 * navigation.js — 3D navigation, GPS tracking, rerouting mixin
 */

export const NavigationMixin = {
    startNavigation() {
        if (!navigator.geolocation) { this._showToast("Geolocation required for navigation.", "error"); return; }
        if (!this.currentRoutes || !this.currentRoutes.routes.length) { this._showToast("Find a route first.", "error"); return; }

        document.querySelector('.sidebar').classList.add('collapsed');
        document.getElementById('nav-overlay').classList.remove('hidden');

        const activeRoute = this.currentRoutes.routes[this.selectedRouteIndex];
        this.navSteps = this._generateSteps(activeRoute);
        this.navCurrentStepIndex = 0;
        this.navStartTime = Date.now();
        this.navTotalDist = activeRoute.distance_m;
        this.navDuration = activeRoute.duration_min;
        this.navOffRouteCount = 0;
        this.navIsRerouting = false;
        this.navAnnounceState = {};
        this.navPreviousMapType = this.map.getMapTypeId ? this.map.getMapTypeId() : 'roadmap';

        const routeTypeEl = document.getElementById('nav-route-type');
        const surfaceStateEl = document.getElementById('nav-surface-state');
        if (routeTypeEl) routeTypeEl.querySelector('span').textContent = activeRoute.name;
        if (surfaceStateEl) surfaceStateEl.querySelector('span').textContent = this._getShadeLabel(activeRoute.avg_shade_percent || 0);
        document.getElementById('nav-step-secondary').textContent = this._getRouteReason(activeRoute);
        document.getElementById('nav-progress-bar').style.width = '0%';
        document.getElementById('nav-progress-text').textContent = '0%';

        // ── Infrastructure warning banner (created dynamically) ─────────
        const navOverlay = document.getElementById('nav-overlay');
        let infraWarnEl = document.getElementById('nav-infra-warning');
        if (!infraWarnEl && navOverlay) {
            infraWarnEl = document.createElement('div');
            infraWarnEl.id = 'nav-infra-warning';
            infraWarnEl.className = 'nav-infra-warning hidden';
            navOverlay.appendChild(infraWarnEl);
        }
        this.navInfraWarning = infraWarnEl;
        this.navInfraWarnState = null; // track last shown state to avoid spam

        this.navWatchId = navigator.geolocation.watchPosition(
            (pos) => this._updateNavigation(pos, activeRoute),
            () => this._showToast("Lost GPS signal.", "error"),
            { enableHighAccuracy: true, maximumAge: 0 }
        );

        if (Controls.mode === 'cyclist' && Controls.showBikeInfra) {
            this.loadBikeInfra();
        }

        const start = activeRoute.polyline[0];
        const next = activeRoute.polyline[1];
        let heading = 0;
        if (next) {
            heading = google.maps.geometry.spherical.computeHeading(
                new google.maps.LatLng(start[1], start[0]),
                new google.maps.LatLng(next[1], next[0])
            );
        }
        this.map.setMapTypeId('hybrid');
        this.map.setOptions({ styles: [], gestureHandling: 'none' });
        this.map.setTilt(45);
        if (typeof this.map.setHeading === 'function') this.map.setHeading(heading);
        this.map.setZoom(19);
        this.map.panTo({ lat: start[1], lng: start[0] });
    },

    _updateNavigation(pos, route) {
        const lat = pos.coords.latitude, lng = pos.coords.longitude;
        const userPos = new google.maps.LatLng(lat, lng);

        if (!this.userMarker) {
            this.userMarker = new google.maps.Marker({
                map: this.map,
                icon: {
                    path: google.maps.SymbolPath.FORWARD_CLOSED_ARROW,
                    scale: 6, fillColor: '#4ADE80', fillOpacity: 1,
                    strokeColor: '#FFFFFF', strokeWeight: 2,
                    rotation: pos.coords.heading || 0
                },
                zIndex: 999
            });
        }
        this.userMarker.setPosition(userPos);
        if (pos.coords.heading) {
            const icon = this.userMarker.getIcon();
            icon.rotation = pos.coords.heading;
            this.userMarker.setIcon(icon);
        }

        const polyCoords = route.polyline.map(c => new google.maps.LatLng(c[1], c[0]));
        let minDist = Infinity, nearestIdx = 0;
        for (let i = 0; i < polyCoords.length; i++) {
            const d = google.maps.geometry.spherical.computeDistanceBetween(userPos, polyCoords[i]);
            if (d < minDist) { minDist = d; nearestIdx = i; }
        }

        if (minDist > 45) {
            this.navOffRouteCount = (this.navOffRouteCount || 0) + 1;
        } else {
            this.navOffRouteCount = 0;
        }

        if (this.navOffRouteCount >= 3 && !this.navIsRerouting && this.endCoords) {
            this.navIsRerouting = true;
            this._showToast('Rerouting from your current position…', 'info');
            this._rerouteDuringNavigation(lat, lng).finally(() => {
                this.navIsRerouting = false;
                this.navOffRouteCount = 0;
            });
        }

        let heading = pos.coords.heading || 0;
        if (nearestIdx < polyCoords.length - 1) {
            heading = google.maps.geometry.spherical.computeHeading(polyCoords[nearestIdx], polyCoords[nearestIdx + 1]);
        }
        if (typeof this.map.setHeading === 'function') this.map.setHeading(heading);
        this.map.setTilt(45);
        this.map.setZoom(19);
        this.map.panTo(userPos);

        const dest = new google.maps.LatLng(this.endCoords.lat, this.endCoords.lng);
        const distToDest = google.maps.geometry.spherical.computeDistanceBetween(userPos, dest);

        const elapsed = (Date.now() - this.navStartTime) / 60000;
        const progress = 1 - (distToDest / this.navTotalDist);
        const etaMin = Math.max(0, this.navDuration - elapsed);

        const textEl = document.getElementById('nav-step-text');
        const distEl = document.getElementById('nav-step-dist');
        const secondaryEl = document.getElementById('nav-step-secondary');
        const etaEl = document.getElementById('nav-eta');
        const remainEl = document.getElementById('nav-remaining');
        const shadeEl = document.getElementById('nav-shade');
        const maneuEl = document.getElementById('nav-maneuver');
        const progressBarEl = document.getElementById('nav-progress-bar');
        const progressTextEl = document.getElementById('nav-progress-text');

        etaEl.querySelector('span').textContent = `${Math.ceil(etaMin)} min`;
        remainEl.querySelector('span').textContent = distToDest >= 1000
            ? `${(distToDest / 1000).toFixed(1)} km`
            : `${Math.round(distToDest)} m`;

        const segments = route.shade_segments || [];
        let currentShade = 0;
        if (segments.length) {
            // shade_segments are sampled points (not 1:1 with the polyline),
            // so map the current polyline progress to the shade sample index.
            const denom = Math.max(1, (polyCoords.length - 1));
            const ratio = Math.max(0, Math.min(1, nearestIdx / denom));
            const segIdx = Math.max(0, Math.min(segments.length - 1, Math.round(ratio * (segments.length - 1))));
            currentShade = segments[segIdx]?.shade_level || 0;
        }
        shadeEl.querySelector('span').textContent = currentShade >= 0.75 ? 'Cool cover' : currentShade >= 0.5 ? 'Mostly shaded' : 'Open sun';

        // ── Real-time infrastructure notice ───────────────────
        const infraSegments = route.infra_segments || [];
        if (this.navInfraWarning && infraSegments.length) {
            const infraNow = infraSegments[nearestIdx] || infraSegments[Math.min(nearestIdx, infraSegments.length - 1)];
            const hasInfra = infraNow?.has_infra ?? true;
            const newState = hasInfra ? 'confirmed' : 'no_data';

            if (newState !== this.navInfraWarnState) {
                this.navInfraWarnState = newState;
                if (!hasInfra) {
                    const mode = Controls.mode || 'pedestrian';
                    const label = mode === 'cyclist' ? 'bike lane' : mode === 'transit' ? 'transit service' : 'sidewalk';
                    this.navInfraWarning.innerHTML = `<i data-lucide="map" style="width:14px;height:14px;flex-shrink:0;"></i><span>No OSM ${label} data for this section</span>`;
                    this.navInfraWarning.classList.remove('hidden');
                    if (window.lucide) lucide.createIcons({ nodes: [this.navInfraWarning] });
                } else {
                    this.navInfraWarning.classList.add('hidden');
                }
            }
        }

        const progressPercent = Math.max(0, Math.min(100, Math.round(progress * 100)));
        progressBarEl.style.width = `${progressPercent}%`;
        progressTextEl.textContent = `${progressPercent}%`;

        if (distToDest < 20) {
            textEl.textContent = "You've arrived!";
            distEl.textContent = "Destination reached";
            secondaryEl.textContent = route.description || 'Trip complete';
            maneuEl.innerHTML = '<i data-lucide="check" style="width:28px;height:28px;"></i>';
            this._highlightPreviewStep(this.navSteps.length - 1);
            if (window.lucide) lucide.createIcons();
            setTimeout(() => this.stopNavigation(), 2000);
            return;
        }

        let nextStepIndex = this.navSteps.findIndex((step, index) => index > 0 && step.polylineIndex >= nearestIdx + 1);
        if (nextStepIndex === -1) nextStepIndex = this.navSteps.length - 1;

        const activeStep = this.navSteps[nextStepIndex] || this.navSteps[this.navSteps.length - 1];
        const followingStep = this.navSteps[nextStepIndex + 1];
        const stepTarget = polyCoords[activeStep.polylineIndex] || dest;
        const distanceToStep = google.maps.geometry.spherical.computeDistanceBetween(userPos, stepTarget);

        textEl.textContent = activeStep.instruction;
        distEl.textContent = activeStep.instruction === 'Arrive at destination'
            ? `${Math.round(distToDest)}m remaining`
            : distanceToStep <= 18 ? 'Now' : `In ${this._formatDistance(distanceToStep)}`;
        secondaryEl.textContent = followingStep
            ? `Then ${followingStep.instruction.charAt(0).toLowerCase()}${followingStep.instruction.slice(1)}`
            : (route.description || 'Final approach to destination');
        maneuEl.innerHTML = `<i data-lucide="${activeStep.lucideIcon || 'arrow-up'}" style="width:28px;height:28px;"></i>`;
        this.navCurrentStepIndex = nextStepIndex;
        this._highlightPreviewStep(nextStepIndex);

        this._maybeAnnounceNavigationStep(activeStep, distanceToStep, nextStepIndex);

        if (distanceToStep <= 18 && nextStepIndex < this.navSteps.length - 1) {
            this.navCurrentStepIndex = nextStepIndex + 1;
        }

        if (window.lucide) lucide.createIcons();
    },

    async _rerouteDuringNavigation(lat, lng) {
        try {
            this._setStart(lat, lng);
            this.startCoords = { lat, lng };
            await this.findRoute({ silent: true });
            if (this.currentRoutes?.routes?.length) {
                const refreshed = this.currentRoutes.routes[this.selectedRouteIndex] || this.currentRoutes.routes[0];
                this.navSteps = this._generateSteps(refreshed);
                this.navTotalDist = refreshed.distance_m;
                this.navDuration = refreshed.duration_min;
            }
        } catch {
            this._showToast('Could not reroute right now.', 'error');
        }
    },

    _maybeAnnounceNavigationStep(step, distanceToStep, stepIndex) {
        if (!step || step.instruction === 'Arrive at destination') return;
        const stage = distanceToStep <= 25 ? 'now' : distanceToStep <= 90 ? 'soon' : null;
        if (!stage) return;
        const key = `${stepIndex}:${stage}`;
        if (this.navAnnounceState?.[key]) return;
        this.navAnnounceState[key] = true;

        const msg = stage === 'now'
            ? `${step.instruction} now`
            : `${step.instruction} in ${this._formatDistance(distanceToStep)}`;
        this._showToast(msg, 'info');
    },

    stopNavigation() {
        if (this.navWatchId) { navigator.geolocation.clearWatch(this.navWatchId); this.navWatchId = null; }
        if (this.userMarker) { this.userMarker.setMap(null); this.userMarker = null; }
        this.clearBikeInfra();
        if (this.transitRouteLine) {
            this.transitRouteLine.setMap(null);
            this.transitRouteLine = null;
        }

        // Remove infra warning element
        if (this.navInfraWarning) {
            this.navInfraWarning.classList.add('hidden');
            this.navInfraWarning = null;
            this.navInfraWarnState = null;
        }

        document.querySelector('.sidebar').classList.remove('collapsed');
        document.getElementById('nav-overlay').classList.add('hidden');

        this.map.setTilt(0);
        if (typeof this.map.setHeading === 'function') this.map.setHeading(0);
        this.map.setMapTypeId(this.navPreviousMapType || 'roadmap');
        this.map.setOptions({
            gestureHandling: 'auto',
            styles: (this.navPreviousMapType === 'roadmap' || !this.navPreviousMapType) ? this._currentMapStyle : []
        });
        this.navCurrentStepIndex = 0;

        if (this.currentRoutes) {
            const bounds = new google.maps.LatLngBounds();
            this.currentRoutes.routes.forEach(r => r.polyline.forEach(c => bounds.extend({ lat: c[1], lng: c[0] })));
            const padding = window.innerWidth <= 768
                ? { bottom: window.innerHeight * 0.4, top: 50, left: 20, right: 20 }
                : { bottom: 60, top: 60, left: 400, right: 60 };
            this.map.fitBounds(bounds, padding);
        }
    },
};
