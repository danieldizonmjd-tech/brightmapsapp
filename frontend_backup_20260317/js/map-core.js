/**
 * map-core.js — Map initialization, markers, view controls, and place details mixin
 */

export const MapCoreMixin = {
    _loadGoogleMapsAPI(apiKey) {
        return new Promise((resolve, reject) => {
            if (window.google && window.google.maps) { resolve(); return; }
            const script = document.createElement('script');
            script.src = `https://maps.googleapis.com/maps/api/js?key=${encodeURIComponent(apiKey)}&libraries=places,marker,geometry&callback=gmInit&loading=async`;
            script.async = true;
            script.defer = true;
            script.onerror = reject;
            window.gmInit = () => resolve();
            document.head.appendChild(script);
        });
    },

    _apiFetch(url, options = {}) {
        const headers = { ...(options.headers || {}) };
        if (this.authToken) headers.Authorization = `Bearer ${this.authToken}`;
        return fetch(url, { ...options, headers });
    },

    _initMap() {
        if (!window.google || !window.google.maps) return;

        window.TransientRipple = class extends google.maps.OverlayView {
            constructor(latlng, map) {
                super();
                this.latlng = latlng;
                this.div = null;
                this.setMap(map);
            }
            onAdd() {
                this.div = document.createElement('div');
                this.div.className = 'wm-map-ripple wm-ripple-animate';
                this.getPanes().overlayMouseTarget.appendChild(this.div);
                // Self-destruct after the animation window.
                window.setTimeout(() => this.setMap(null), 650);
            }
            draw() {
                const proj = this.getProjection();
                const pos = proj?.fromLatLngToDivPixel?.(this.latlng);
                if (!this.div || !pos) return;
                this.div.style.left = pos.x + 'px';
                this.div.style.top = pos.y + 'px';
            }
            onRemove() {
                if (this.div) { this.div.remove(); this.div = null; }
            }
        };

        window.CustomMarker = class extends google.maps.OverlayView {
            constructor(latlng, map, html, offsetX = -14, offsetY = -28) {
                super();
                this.latlng = latlng;
                this.html = html;
                this.offsetX = offsetX;
                this.offsetY = offsetY;
                this.div = null;
                this.setMap(map);
                this.onClick = null;
            }
            onAdd() {
                this.div = document.createElement('div');
                this.div.style.position = 'absolute';
                this.div.style.cursor = 'pointer';
                this.div.innerHTML = this.html;
                // Marker pop-in animation class lives on the inner .custom-marker node.
                const inner = this.div.firstElementChild;
                if (inner) {
                    inner.classList.add('wm-marker-enter');
                    window.setTimeout(() => inner.classList.remove('wm-marker-enter'), 700);
                }
                if (this.onClick) {
                    this.div.addEventListener('click', (e) => { e.stopPropagation(); this.onClick(); });
                }
                this.getPanes().overlayMouseTarget.appendChild(this.div);
            }
            draw() {
                const proj = this.getProjection();
                const pos = proj.fromLatLngToDivPixel(this.latlng);
                if (this.div && pos) {
                    const x = (pos.x + this.offsetX) + 'px';
                    const y = (pos.y + this.offsetY) + 'px';
                    // Batch DOM writes in a single rAF to avoid mid-frame style thrashing
                    if (!this._drawRaf) {
                        this._drawRaf = requestAnimationFrame(() => {
                            this._drawRaf = null;
                            this.div.style.left = x;
                            this.div.style.top = y;
                        });
                    }
                }
            }
            onRemove() {
                if (this.div) { this.div.parentNode.removeChild(this.div); this.div = null; }
            }
        };

        const lightStyle = [
            { elementType: "geometry", stylers: [{ color: "#F3F5FB" }] },
            { elementType: "labels.text.stroke", stylers: [{ color: "#F3F5FB" }] },
            { elementType: "labels.text.fill", stylers: [{ color: "#334155" }] },
            { featureType: "poi.business", stylers: [{ visibility: "off" }] },
            { featureType: "poi.attraction", stylers: [{ visibility: "off" }] },
            { featureType: "poi.park", elementType: "geometry", stylers: [{ color: "#D7F6E6" }] },
            { featureType: "poi.park", elementType: "labels.text.fill", stylers: [{ color: "#166534" }] },
            { featureType: "road", elementType: "geometry", stylers: [{ color: "#FFFFFF" }] },
            { featureType: "road", elementType: "geometry.stroke", stylers: [{ color: "#CBD5E1" }] },
            { featureType: "road", elementType: "labels.text.fill", stylers: [{ color: "#475569" }] },
            { featureType: "road.highway", elementType: "geometry", stylers: [{ color: "#E9ECF7" }] },
            { featureType: "transit", stylers: [{ visibility: "off" }] },
            { featureType: "water", elementType: "geometry", stylers: [{ color: "#CFE8FF" }] },
            { featureType: "water", elementType: "labels.text.fill", stylers: [{ color: "#1D4ED8" }] },
        ];

        const darkStyle = [
            { elementType: "geometry", stylers: [{ color: "#0F172A" }] },
            { elementType: "labels.text.stroke", stylers: [{ color: "#0F172A" }] },
            { elementType: "labels.text.fill", stylers: [{ color: "#9CA3AF" }] },
            { featureType: "administrative.locality", elementType: "labels.text.fill", stylers: [{ color: "#D1D5DB" }] },
            { featureType: "poi", elementType: "labels.text.fill", stylers: [{ color: "#6B7280" }] },
            { featureType: "poi.park", elementType: "geometry", stylers: [{ color: "#064E3B" }] },
            { featureType: "poi.park", elementType: "labels.text.fill", stylers: [{ color: "#34D399" }] },
            { featureType: "road", elementType: "geometry", stylers: [{ color: "#1E293B" }] },
            { featureType: "road", elementType: "geometry.stroke", stylers: [{ color: "#334155" }] },
            { featureType: "road", elementType: "labels.text.fill", stylers: [{ color: "#94A3B8" }] },
            { featureType: "road.highway", elementType: "geometry", stylers: [{ color: "#334155" }] },
            { featureType: "road.highway", elementType: "geometry.stroke", stylers: [{ color: "#475569" }] },
            { featureType: "transit", elementType: "geometry", stylers: [{ color: "#1E1B4B" }] },
            { featureType: "transit.station", elementType: "labels.text.fill", stylers: [{ color: "#60A5FA" }] },
            { featureType: "water", elementType: "geometry", stylers: [{ color: "#020617" }] },
            { featureType: "water", elementType: "labels.text.fill", stylers: [{ color: "#3B82F6" }] }
        ];

        const savedTheme = localStorage.getItem('wm-theme') || 'light';
        document.documentElement.setAttribute('data-theme', savedTheme);

        this._lightStyle = lightStyle;
        this._darkStyle = darkStyle;
        this.map = new google.maps.Map(document.getElementById('map'), {
            center: { lat: 33.749, lng: -84.388 },
            zoom: 14,
            styles: savedTheme === 'dark' ? darkStyle : lightStyle,
            disableDefaultUI: true,
            gestureHandling: 'greedy',
            zoomControl: true,
            streetViewControl: true,
            streetViewControlOptions: {
                position: google.maps.ControlPosition.RIGHT_BOTTOM,
            },
        });

        this.map.addListener('idle', () => {
            const zoom = this.map.getZoom();
            // Scooters and transit work at any zoom
            if (Controls.showScooters) this.loadScootersNearby();
            if (Controls.showTransitStops) this.loadTransitNearby();
            // Bounded-area APIs require zoom >= 13 to keep bbox under 0.15°
            if (zoom < 13) return;
            if (Controls.showBikeInfra) this.loadBikeInfra();
            if (Controls.showAvoidAreas) this.loadAvoidAreas();
            if (Controls.showCrime) this.loadCrimeHeatmap();
            if (Controls.showShadows) this._loadShadowOverlay();
        });

        this.map.addListener('click', (e) => {
            if (e.placeId) {
                e.stop();
                this._showPlaceDetails(e.placeId, e.latLng);
                return;
            }
            if (e.latLng) {
                // Quick feedback: even when you're not "placing" a destination yet.
                this._spawnMapRipple?.(e.latLng);
                this._onMapClick(e.latLng.lat(), e.latLng.lng());
            }
        });
    },

    _spawnMapRipple(latLng) {
        if (!latLng || !this.map) return;
        if (window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches) return;
        const now = performance.now();
        if (this._lastRippleAt && (now - this._lastRippleAt) < 120) return; // de-spam double-taps
        this._lastRippleAt = now;
        try {
            // OverlayView positions in map pixel space so the ripple tracks the click precisely.
            new TransientRipple(latLng, this.map);
        } catch (e) {
            // Non-critical: fail silently
        }
    },

    get _currentMapStyle() {
        const theme = document.documentElement.getAttribute('data-theme');
        return theme === 'dark' ? (this._darkStyle || []) : (this._lightStyle || []);
    },

    setMapType(type) {
        if (!this.map) return;
        this.map.setMapTypeId(type);
        if (type === 'satellite' || type === 'hybrid') {
            this.map.setOptions({ styles: [] });
        } else {
            this.map.setOptions({ styles: this._currentMapStyle });
        }
    },

    toggle3D(enabled) {
        if (!this.map) return;
        if (enabled) {
            this.map.setMapTypeId('hybrid');
            this.map.setOptions({ styles: [] });
            this.map.setTilt(45);
        } else {
            this.map.setMapTypeId('roadmap');
            this.map.setOptions({ styles: this._currentMapStyle });
            this.map.setTilt(0);
        }
    },

    _onMapClick(lat, lng) {
        if (this.mapPickTarget !== 'end') return;
        this._setEnd(lat, lng);
        this._reverseGeocode(lat, lng, 'end-input');
        this._setStartEditingLock(false);
        this.mapPickTarget = null;
        document.getElementById('end-input')?.blur();
        if (Controls.showTransitStops) this.loadTransitNearby(lat, lng);
        if (Controls.showScooters) this.loadScootersNearby(lat, lng);
        this._updateFindBtn();
    },

    _openPlaceSheet() {
        const sheet = document.getElementById('map-place-sheet');
        const section = document.getElementById('place-section');
        if (this._placeSheetHideTimer) {
            clearTimeout(this._placeSheetHideTimer);
            this._placeSheetHideTimer = null;
        }
        if (section) {
            section.classList.remove('hidden');
            section.setAttribute('aria-hidden', 'false');
        }
        if (sheet) sheet.classList.add('open');
    },

    _closePlaceSheet() {
        const sheet = document.getElementById('map-place-sheet');
        const section = document.getElementById('place-section');

        if (sheet) sheet.classList.remove('open');
        if (section) section.setAttribute('aria-hidden', 'true');

        // Hide content after the slide-out so focusable elements don't remain tabbable.
        if (this._placeSheetHideTimer) clearTimeout(this._placeSheetHideTimer);
        this._placeSheetHideTimer = window.setTimeout(() => {
            section?.classList.add('hidden');
            this._placeSheetHideTimer = null;
        }, 420);
    },

    async _showPlaceDetails(placeId, latLng) {
        if (!this.placesService) this.placesService = new google.maps.places.PlacesService(this.map);
        const fields = [
            'name', 'rating', 'user_ratings_total', 'formatted_address', 'photos',
            'opening_hours', 'reviews', 'website', 'formatted_phone_number',
            'international_phone_number', 'price_level', 'geometry', 'url',
            'editorial_summary', 'business_status', 'types'
        ];
        this.placesService.getDetails({ placeId, fields }, (place, status) => {
            if (status !== google.maps.places.PlacesServiceStatus.OK || !place) return;

            const section = document.getElementById('place-section');
            const content = document.getElementById('place-card-content');
            if (!section || !content) return;

            const resolvedLatLng = latLng || place.geometry?.location;

            content.innerHTML = this._buildPlaceCardHTML(place);
            this._wirePlaceCardInteractions(place);
            this._openPlaceSheet();
            if (window.lucide) lucide.createIcons();

            const dirBtn = content.querySelector('.pc-directions-btn');
            if (dirBtn && resolvedLatLng) {
                dirBtn.addEventListener('click', () => {
                    const lat = typeof resolvedLatLng.lat === 'function' ? resolvedLatLng.lat() : resolvedLatLng.lat;
                    const lng = typeof resolvedLatLng.lng === 'function' ? resolvedLatLng.lng() : resolvedLatLng.lng;
                    this._setEnd(lat, lng);
                    const endInput = document.getElementById('end-input');
                    if (endInput) endInput.value = place.name;
                    this._updateFindBtn?.();
                    this._closePlaceSheet();
                });
            }
        });
    },

    _buildPlaceCardHTML(place) {
        const esc = (value) => this._escapeHtml(value || '');
        const ratingInt = Math.round(place.rating || 0);
        const fullStars = '\u2605'.repeat(ratingInt);
        const emptyStars = '\u2605'.repeat(5 - ratingInt);
        const isOpen = place.opening_hours?.isOpen?.();
        const openBadge = isOpen === true
            ? '<span class="pc-badge pc-open">Open</span>'
            : isOpen === false ? '<span class="pc-badge pc-closed">Closed</span>' : '';
        const price = place.price_level ? '<span class="pc-badge pc-price">' + '$'.repeat(place.price_level) + '</span>' : '';
        const photoUrls = (place.photos || []).slice(0, 12).map((p) => p.getUrl({ maxWidth: 1200, maxHeight: 700 }));
        const photoHtml = photoUrls.length
            ? `<div class="place-card-hero" data-photo-count="${photoUrls.length}">
                    <img src="${photoUrls[0]}" class="place-card-photo" alt="${esc(place.name)}" id="place-photo-main" />
                    ${photoUrls.length > 1 ? `<button class="photo-nav prev" id="place-photo-prev" aria-label="Previous photo"><i data-lucide="chevron-left"></i></button>
                    <button class="photo-nav next" id="place-photo-next" aria-label="Next photo"><i data-lucide="chevron-right"></i></button>
                    <div class="photo-counter" id="place-photo-counter">1 / ${photoUrls.length}</div>` : ''}
                    <div class="place-card-hero-overlay"><div class="place-card-hero-badges">${openBadge}${price}</div></div>
               </div>`
            : `<div class="place-card-hero place-card-hero--empty"><div class="place-card-hero-overlay"><div class="place-card-hero-badges">${openBadge}${price}</div></div></div>`;
        const compactAddress = place.formatted_address ? place.formatted_address.split(',').slice(0, 2).join(',').trim() : '';
        const phoneValue = place.international_phone_number || place.formatted_phone_number || '';
        const phoneLink = phoneValue ? `tel:${phoneValue.replace(/[^+\d]/g, '')}` : '';
        const addressHtml = compactAddress
            ? `<div class="pc-meta-row"><i data-lucide="map-pin"></i><span>${esc(compactAddress)}</span></div>` : '';
        const phoneHtml = phoneValue
            ? `<div class="pc-meta-row"><i data-lucide="phone"></i><a class="pc-link" href="${phoneLink}">${esc(phoneValue)}</a></div>` : '';

        const aiOverview = place.editorial_summary?.overview
            ? `<div class="place-card-about"><div class="pc-about-label">Google AI Overview</div><p>${esc(place.editorial_summary.overview)}</p></div>`
            : '';

        const aboutBits = [];
        if (place.business_status) aboutBits.push(place.business_status.replaceAll('_', ' '));
        if (Array.isArray(place.types) && place.types.length) {
            aboutBits.push(place.types.slice(0, 4).map(t => t.replaceAll('_', ' ')).join(' • '));
        }
        const aboutHtml = aboutBits.length
            ? `<div class="place-card-about"><div class="pc-about-label">About</div><p>${esc(aboutBits.join(' | '))}</p></div>`
            : '';

        const hoursHtml = Array.isArray(place.opening_hours?.weekday_text) && place.opening_hours.weekday_text.length
            ? `<div class="place-card-hours"><div class="pc-about-label">Hours</div>${place.opening_hours.weekday_text.slice(0, 7).map(h => `<div class="pc-meta-row"><i data-lucide="clock-3"></i><span>${esc(h)}</span></div>`).join('')}</div>`
            : '';

        const reviews = (place.reviews || []).slice(0, 10);
        const reviewsHtml = reviews.length ? `<details class="pc-reviews-details">
            <summary class="pc-reviews-summary">
                <span>All Reviews (${reviews.length})</span>
                <i data-lucide="chevron-down"></i>
            </summary>
            <div class="pc-reviews-list">${reviews.map((r) => {
            const rStars = '\u2605'.repeat(r.rating || 0);
            const reviewText = (r.text || '').length > 360 ? `${esc(r.text.substring(0, 360))}\u2026` : esc(r.text || '');
            return `<div class="pc-review">
                    <div class="pc-review-head">
                        <span class="pc-review-author">${esc(r.author_name || 'Reviewer')}</span>
                        <span class="pc-review-stars">${rStars}</span>
                        <span class="pc-review-time">${esc(r.relative_time_description || '')}</span>
                    </div>
                    <p class="pc-review-text">${reviewText}</p>
                </div>`;
        }).join('')}</div>
        </details>` : '';
        const websiteBtnHtml = place.website
            ? `<a href="${place.website}" target="_blank" rel="noopener" class="pc-action-btn pc-website-btn"><i data-lucide="external-link"></i><span>Website</span></a>` : '';

        const listingHtml = `<div class="place-card-about place-google-listing">
            <div class="pc-about-label">Google Listing</div>
            <div class="pc-listing-row"><span>Rating</span><strong>${place.rating ? place.rating.toFixed(1) : 'N/A'}</strong></div>
            <div class="pc-listing-row"><span>Total Reviews</span><strong>${(place.user_ratings_total || 0).toLocaleString()}</strong></div>
            ${phoneValue ? `<div class="pc-listing-row"><span>Phone</span><a class="pc-link" href="${phoneLink}">${esc(phoneValue)}</a></div>` : ''}
            ${compactAddress ? `<div class="pc-listing-row"><span>Address</span><strong>${esc(compactAddress)}</strong></div>` : ''}
        </div>`;
        return `<div class="place-card">
            ${photoHtml}
            <div class="place-card-body">
                <h3 class="place-card-name">${esc(place.name)}</h3>
                ${place.rating ? `<div class="place-card-rating">
                    <span class="pc-stars-full">${fullStars}</span><span class="pc-stars-empty">${emptyStars}</span>
                    <span class="pc-rating-num">${place.rating.toFixed(1)}</span>
                    <span class="pc-rating-count">${(place.user_ratings_total || 0).toLocaleString()} reviews</span>
                </div>` : ''}
                ${(addressHtml || phoneHtml) ? `<div class="place-card-meta">${addressHtml}${phoneHtml}</div>` : ''}
                ${listingHtml}
                ${aiOverview}
                ${aboutHtml}
                ${hoursHtml}
                ${reviewsHtml ? `<div class="place-card-reviews">${reviewsHtml}</div>` : ''}
                <div class="place-card-actions">
                    <button class="pc-action-btn pc-directions-btn"><i data-lucide="navigation"></i><span>Directions</span></button>
                    ${websiteBtnHtml}
                </div>
            </div>
        </div>`;
    },

    _wirePlaceCardInteractions(place) {
        const photos = (place.photos || []).slice(0, 12).map((p) => p.getUrl({ maxWidth: 1200, maxHeight: 700 }));
        if (photos.length <= 1) return;
        let idx = 0;
        const mainImg = document.getElementById('place-photo-main');
        const counter = document.getElementById('place-photo-counter');
        const render = () => {
            if (mainImg) mainImg.src = photos[idx];
            if (counter) counter.textContent = `${idx + 1} / ${photos.length}`;
        };
        document.getElementById('place-photo-prev')?.addEventListener('click', (e) => {
            e.preventDefault();
            e.stopPropagation();
            idx = (idx - 1 + photos.length) % photos.length;
            render();
        });
        document.getElementById('place-photo-next')?.addEventListener('click', (e) => {
            e.preventDefault();
            e.stopPropagation();
            idx = (idx + 1) % photos.length;
            render();
        });
    },

    _escapeHtml(value) {
        return String(value)
            .replaceAll('&', '&amp;')
            .replaceAll('<', '&lt;')
            .replaceAll('>', '&gt;')
            .replaceAll('"', '&quot;')
            .replaceAll("'", '&#39;');
    },

    _initMarkers() { },

    _setStart(lat, lng) {
        this.startCoords = { lat, lng };
        if (this.startMarker) this.startMarker.setMap(null);
        this.startMarker = new CustomMarker({ lat, lng }, this.map, this._createMarkerHTML('start'), -18, -52);
    },

    _setEnd(lat, lng) {
        this.endCoords = { lat, lng };
        if (this.endMarker) this.endMarker.setMap(null);
        this.endMarker = new CustomMarker({ lat, lng }, this.map, this._createMarkerHTML('end'), -18, -52);
        this._setStartEditingLock(false);
    },

    _createMarkerHTML(type) {
        const label = type === 'start' ? 'S' : 'D';
        return `<div class="custom-marker">
            <div class="marker-shell ${type}">
                <div class="marker-core"></div>
                <div class="marker-label">${label}</div>
            </div>
        </div>`;
    },

    _setStartEditingLock(locked) {
        const startInput = document.getElementById('start-input');
        const clearStart = document.getElementById('clear-start');
        const useLocation = document.getElementById('use-location');
        if (startInput) {
            startInput.disabled = !!locked;
            startInput.placeholder = locked ? 'Start defaults to your location' : 'Starting point';
        }
        if (clearStart) clearStart.disabled = !!locked;
        if (useLocation) useLocation.disabled = !!locked;
    },

    toggleStreetView() {
        if (!this.map) return false;
        const panorama = this.map.getStreetView();
        const nextVisible = !panorama.getVisible();
        if (nextVisible) {
            const center = this.map.getCenter();
            panorama.setPosition(center);
            panorama.setPov({ heading: this.map.getHeading?.() || 0, pitch: 0 });
        }
        panorama.setVisible(nextVisible);
        return nextVisible;
    },
};
