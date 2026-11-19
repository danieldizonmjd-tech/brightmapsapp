/**
 * geocoding.js — Inputs, geocoding, saved places, and recent trips mixin
 */

export const GeocodingMixin = {
    _getBestUserPosition(options = {}) {
        const {
            desiredAccuracyM = 40,
            firstFixTimeoutMs = 12000,
            refineMaxMs = 8000,
        } = options;

        return new Promise((resolve, reject) => {
            if (!navigator.geolocation) {
                reject(new Error('Geolocation not supported'));
                return;
            }

            let resolved = false;
            let bestPos = null;
            let watchId = null;
            let refineTimer = null;

            const finish = (pos) => {
                if (resolved) return;
                resolved = true;
                if (refineTimer) clearTimeout(refineTimer);
                if (watchId != null) navigator.geolocation.clearWatch(watchId);
                resolve(pos);
            };

            const fail = (err) => {
                if (resolved) return;
                resolved = true;
                if (refineTimer) clearTimeout(refineTimer);
                if (watchId != null) navigator.geolocation.clearWatch(watchId);
                reject(err || new Error('Unable to retrieve location'));
            };

            const tryRefine = (initialPos) => {
                bestPos = initialPos;
                const initialAcc = Number(initialPos?.coords?.accuracy ?? 9999);
                if (initialAcc <= desiredAccuracyM) {
                    finish(initialPos);
                    return;
                }

                // Watch briefly and keep the best (lowest) accuracy reading.
                watchId = navigator.geolocation.watchPosition(
                    (pos) => {
                        const acc = Number(pos?.coords?.accuracy ?? 9999);
                        const bestAcc = Number(bestPos?.coords?.accuracy ?? 9999);
                        if (acc < bestAcc) bestPos = pos;
                        if (acc <= desiredAccuracyM) finish(bestPos);
                    },
                    () => {
                        // If watch fails, fall back to whatever we got initially.
                        finish(bestPos);
                    },
                    { enableHighAccuracy: true, maximumAge: 0, timeout: Math.max(8000, firstFixTimeoutMs) }
                );

                refineTimer = window.setTimeout(() => finish(bestPos), refineMaxMs);
            };

            navigator.geolocation.getCurrentPosition(
                (pos) => tryRefine(pos),
                (err) => fail(err),
                { enableHighAccuracy: true, timeout: firstFixTimeoutMs, maximumAge: 0 }
            );
        });
    },

    _setDefaultStartFromUserLocation() {
        if (this.startCoords) return;
        const startInput = document.getElementById('start-input');
        if (startInput && !startInput.value.trim()) {
            startInput.value = 'Locating your position...';
        }

        if (!navigator.geolocation) {
            if (startInput) startInput.value = 'Atlanta, GA';
            this._showToast('Geolocation not supported in this browser.', 'error');
            return;
        }

        const applyLocation = (pos) => {
            const lat = pos.coords.latitude;
            const lng = pos.coords.longitude;
            this._setStart(lat, lng);
            this._reverseGeocode(lat, lng, 'start-input');
            this.map?.setCenter({ lat, lng });
            this.map?.setZoom(15);
            this._updateFindBtn();
        };

        const fallbackToCoarse = () => {
            navigator.geolocation.getCurrentPosition(
                (pos) => applyLocation(pos),
                () => {
                    if (startInput && (!startInput.value || startInput.value.includes('Locating'))) {
                        startInput.value = 'Atlanta, GA';
                    }
                    this._showToast('Could not get your location. Allow location permissions and retry.', 'error');
                },
                { enableHighAccuracy: false, timeout: 14000, maximumAge: 60000 }
            );
        };

        this._getBestUserPosition({ desiredAccuracyM: 35, firstFixTimeoutMs: 12000, refineMaxMs: 9000 })
            .then((pos) => applyLocation(pos))
            .catch(() => fallbackToCoarse());
    },

    _initInputs() {
        const startInput = document.getElementById('start-input');
        const endInput = document.getElementById('end-input');
        const geoResults = document.getElementById('geocode-results');

        startInput.addEventListener('input', () => this._onGeoInput(startInput, 'start'));
        endInput.addEventListener('input', () => this._onGeoInput(endInput, 'end'));
        endInput.addEventListener('keydown', (e) => {
            if (e.key === 'Enter' && this.startCoords && this.endCoords) this.findRoute();
        });
        startInput.addEventListener('focus', () => {
            if (!this.endCoords) {
                this._showToast('Pick a destination first, then adjust your start.', 'info');
                startInput.blur();
                return;
            }
            this.activeGeoInput = 'start';
            this.mapPickTarget = null;
        });
        endInput.addEventListener('focus', () => {
            this.activeGeoInput = 'end';
            this.mapPickTarget = 'end';
            this._showToast('Tap the map to set destination.', 'info');
        });

        document.getElementById('use-location').addEventListener('click', () => this._useCurrentLocation());

        document.getElementById('clear-start').addEventListener('click', () => {
            startInput.value = '';
            this.startCoords = null;
            if (this.startMarker) { this.startMarker.setMap(null); this.startMarker = null; }
            this._updateFindBtn();
        });

        document.getElementById('clear-end').addEventListener('click', () => {
            endInput.value = '';
            this.endCoords = null;
            if (this.endMarker) { this.endMarker.setMap(null); this.endMarker = null; }
            this._setStartEditingLock(true);
            this._updateFindBtn();
        });

        document.addEventListener('click', (e) => {
            if (!e.target.closest('.input-wrapper') && !e.target.closest('.geocode-results')) {
                geoResults.classList.add('hidden');
                this.mapPickTarget = null;
            }
        });
    },

    _initSearchConvenience() {
        const swapBtn = document.getElementById('swap-route-btn');
        const homeBtn = document.getElementById('quick-home');
        const workBtn = document.getElementById('quick-work');

        swapBtn?.addEventListener('click', () => this._swapEndpoints());
        homeBtn?.addEventListener('click', () => this._handleSavedPlaceAction('home'));
        workBtn?.addEventListener('click', () => this._handleSavedPlaceAction('work'));
    },

    _swapEndpoints() {
        const startInput = document.getElementById('start-input');
        const endInput = document.getElementById('end-input');
        if (!startInput || !endInput) return;

        const startText = startInput.value;
        const endText = endInput.value;
        const startCoords = this.startCoords ? { ...this.startCoords } : null;
        const endCoords = this.endCoords ? { ...this.endCoords } : null;

        startInput.value = endText;
        endInput.value = startText;
        this.startCoords = endCoords;
        this.endCoords = startCoords;

        if (this.startMarker) this.startMarker.setMap(null);
        if (this.endMarker) this.endMarker.setMap(null);
        this.startMarker = null;
        this.endMarker = null;

        if (this.startCoords) this._setStart(this.startCoords.lat, this.startCoords.lng);
        if (this.endCoords) this._setEnd(this.endCoords.lat, this.endCoords.lng);

        this._updateFindBtn();
        if (this.startCoords && this.endCoords) this.findRoute({ silent: true });
    },

    _handleSavedPlaceAction(type) {
        const target = this.savedPlaces[type];
        const endInput = document.getElementById('end-input');
        if (!endInput) return;

        if (!target) {
            if (!this.endCoords || !endInput.value.trim()) {
                this._showToast(`Set a destination first, then tap ${type} again to save it.`, 'info');
                return;
            }
            const shouldSave = window.confirm(`Save current destination as ${type[0].toUpperCase() + type.slice(1)}?`);
            if (!shouldSave) return;
            this.savedPlaces[type] = {
                name: endInput.value.trim(),
                lat: this.endCoords.lat,
                lng: this.endCoords.lng,
            };
            this._persistSavedPlaces();
            this._showToast(`${type[0].toUpperCase() + type.slice(1)} saved.`, 'success');
            return;
        }

        this._setEnd(target.lat, target.lng);
        endInput.value = target.name;
        this._updateFindBtn();
        this.map?.panTo({ lat: target.lat, lng: target.lng });
        if (this.startCoords) this.findRoute({ silent: true });
    },

    _loadSavedPlaces() {
        try {
            this.savedPlaces = JSON.parse(localStorage.getItem('wm-saved-places') || '{}') || {};
        } catch {
            this.savedPlaces = {};
        }
    },

    _persistSavedPlaces() {
        localStorage.setItem('wm-saved-places', JSON.stringify(this.savedPlaces || {}));
        this._pushUserState();
    },

    _loadRecentTrips() {
        try {
            this.recentTrips = JSON.parse(localStorage.getItem('wm-recent-trips') || '[]') || [];
        } catch {
            this.recentTrips = [];
        }
    },

    _persistRecentTrips() {
        localStorage.setItem('wm-recent-trips', JSON.stringify(this.recentTrips.slice(0, 6)));
        this._pushUserState();
    },

    _rememberTrip(mode) {
        const startInput = document.getElementById('start-input');
        const endInput = document.getElementById('end-input');
        if (!startInput || !endInput || !this.startCoords || !this.endCoords) return;
        const startName = startInput.value.trim();
        const endName = endInput.value.trim();
        if (!startName || !endName) return;

        const key = `${startName}|${endName}|${mode}`;
        const filtered = this.recentTrips.filter(t => t.key !== key);
        filtered.unshift({
            key,
            mode,
            startName,
            endName,
            startCoords: this.startCoords,
            endCoords: this.endCoords,
            updatedAt: Date.now(),
        });
        this.recentTrips = filtered.slice(0, 6);
        this._persistRecentTrips();
        this._renderRecentTrips();
    },

    _renderRecentTrips() {
        const container = document.getElementById('recent-trips');
        if (!container) return;
        if (!this.recentTrips?.length) {
            container.innerHTML = '<p class="recent-empty">No recent trips yet.</p>';
            return;
        }

        container.innerHTML = this.recentTrips.slice(0, 4).map((trip, idx) => `
            <button class="recent-trip-btn" data-recent-index="${idx}" title="${this._escapeHtml(trip.startName)} to ${this._escapeHtml(trip.endName)}">
                <span class="recent-trip-main">${this._escapeHtml(trip.endName)}</span>
                <span class="recent-trip-sub">from ${this._escapeHtml(trip.startName)}</span>
            </button>
        `).join('');

        container.querySelectorAll('.recent-trip-btn').forEach(btn => {
            btn.addEventListener('click', () => {
                const i = Number(btn.dataset.recentIndex);
                const trip = this.recentTrips[i];
                if (!trip) return;
                this._applyRecentTrip(trip);
            });
        });
    },

    _applyRecentTrip(trip) {
        const startInput = document.getElementById('start-input');
        const endInput = document.getElementById('end-input');
        if (!startInput || !endInput) return;

        startInput.value = trip.startName;
        endInput.value = trip.endName;
        this._setStart(trip.startCoords.lat, trip.startCoords.lng);
        this._setEnd(trip.endCoords.lat, trip.endCoords.lng);

        if (trip.mode && document.querySelector(`.mode-btn[data-mode="${trip.mode}"]`)) {
            document.querySelectorAll('.mode-btn').forEach(b => b.classList.remove('active'));
            const btn = document.querySelector(`.mode-btn[data-mode="${trip.mode}"]`);
            btn.classList.add('active');
            if (window.Controls) Controls.mode = trip.mode;
        }

        this._updateFindBtn();
        this.findRoute({ silent: true });
    },

    queueRouteRefresh() {
        clearTimeout(this._routeRefreshTimer);
        this._routeRefreshTimer = setTimeout(() => {
            if (this.startCoords && this.endCoords) this.findRoute({ silent: true });
        }, 350);
    },

    _useCurrentLocation(force = false) {
        if (!navigator.geolocation) { this._showToast("Geolocation not supported.", "error"); return; }
        if (!force && !this.endCoords) {
            this._showToast('Set a destination first, then you can change your starting point.', 'info');
            return;
        }
        const btn = document.getElementById('use-location');
        if (btn) btn.classList.add('loading');
        this._getBestUserPosition({ desiredAccuracyM: 35, firstFixTimeoutMs: 12000, refineMaxMs: 9000 })
            .then((pos) => {
                const lat = pos.coords.latitude, lng = pos.coords.longitude;
                this._setStart(lat, lng);
                this._reverseGeocode(lat, lng, 'start-input');
                this.map.panTo({ lat, lng });
                this.map.setZoom(15);
                this._updateFindBtn();
            })
            .catch(() => {
                this._showToast("Unable to retrieve location.", "error");
            })
            .finally(() => {
                if (btn) btn.classList.remove('loading');
            });
    },

    _onGeoInput(input, type) {
        const query = input.value.trim();
        if (query.length < 3) { document.getElementById('geocode-results').classList.add('hidden'); return; }
        clearTimeout(this.geocodeTimeout);
        this.geocodeTimeout = setTimeout(() => this._geocode(query, type), 400);
    },

    async _geocode(query, type) {
        const resultsList = document.getElementById('geocode-results');
        if (!this.autocompleteService) {
            this.autocompleteService = new google.maps.places.AutocompleteService();
            this.placesService = new google.maps.places.PlacesService(this.map);
        }
        try {
            this.autocompleteService.getPlacePredictions(
                { input: query, locationBias: this.map.getBounds() },
                (predictions, status) => {
                    if (status !== google.maps.places.PlacesServiceStatus.OK || !predictions) {
                        resultsList.classList.add('hidden'); return;
                    }
                    resultsList.innerHTML = '';
                    predictions.slice(0, 5).forEach(item => {
                        const li = document.createElement('li');
                        li.textContent = item.description;
                        li.addEventListener('click', () => {
                            this.placesService.getDetails({ placeId: item.place_id, fields: ['geometry'] }, (place, pStatus) => {
                                if (pStatus === google.maps.places.PlacesServiceStatus.OK && place.geometry) {
                                    const lat = place.geometry.location.lat(), lng = place.geometry.location.lng();
                                    if (type === 'start') {
                                        if (!this.endCoords) {
                                            this._showToast('Set a destination first, then update the start point.', 'info');
                                            return;
                                        }
                                        this._setStart(lat, lng);
                                        document.getElementById('start-input').value = item.description.split(',').slice(0, 2).join(',');
                                    } else {
                                        this._setEnd(lat, lng);
                                        document.getElementById('end-input').value = item.description.split(',').slice(0, 2).join(',');
                                    }
                                    this.map.panTo({ lat, lng });
                                    this.map.setZoom(15);
                                    resultsList.classList.add('hidden');
                                    this._updateFindBtn();
                                }
                            });
                        });
                        resultsList.appendChild(li);
                    });
                    resultsList.classList.remove('hidden');
                }
            );
        } catch (err) { console.error('Geocoding error:', err); }
    },

    async _reverseGeocode(lat, lng, inputId) {
        if (!this.geocoder) this.geocoder = new google.maps.Geocoder();
        try {
            this.geocoder.geocode({ location: { lat, lng } }, (results, status) => {
                if (status === "OK" && results[0]) {
                    document.getElementById(inputId).value = results[0].formatted_address.split(',').slice(0, 2).join(',').trim();
                }
            });
        } catch (err) { /* silent */ }
    },
};
