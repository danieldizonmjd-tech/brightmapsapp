/**
 * routing.js — Find route, display, cards, preview, steps, elevation mixin
 */

export const RoutingMixin = {
    _initFindRouteBtn() {
        document.getElementById('find-route-btn').addEventListener('click', () => this.findRoute());
        document.getElementById('start-nav-btn').addEventListener('click', () => this.startNavigation());
        document.getElementById('stop-nav-btn').addEventListener('click', () => this.stopNavigation());
        document.getElementById('close-preview').addEventListener('click', () => {
            document.getElementById('preview-section').classList.add('hidden');
        });
        document.getElementById('nav-recenter-btn').addEventListener('click', () => {
            if (this.userMarker) this.map.panTo(this.userMarker.getPosition());
        });
        document.getElementById('recenter-btn').addEventListener('click', () => {
            if (!navigator.geolocation) return;
            const locate = this._getBestUserPosition
                ? this._getBestUserPosition({ desiredAccuracyM: 35, firstFixTimeoutMs: 12000, refineMaxMs: 9000 })
                : new Promise((resolve, reject) => navigator.geolocation.getCurrentPosition(resolve, reject, { enableHighAccuracy: true, maximumAge: 0, timeout: 12000 }));

            locate.then((pos) => {
                this.map.panTo({ lat: pos.coords.latitude, lng: pos.coords.longitude });
                this.map.setZoom(16);
            }).catch(() => {
                this._showToast?.('Unable to get your location. Check permissions.', 'error');
            });
        });
    },

    _updateFindBtn() {
        document.getElementById('find-route-btn').disabled = !(this.startCoords && this.endCoords);
    },

    hasRouteEndpoints() { return !!(this.startCoords && this.endCoords); },
    isNavigating() { return !!this.navWatchId; },

    async findRoute(options = {}) {
        const { silent = false } = options;
        if (!this._ensureAccessForRouting()) return;
        if (!this.startCoords || !this.endCoords) return;
        if (this._isFindingRoute) return;
        this._isFindingRoute = true;
        this._showLoading(true);
        this._clearRoutes();

        // Car mode: use Google Maps DirectionsService client-side, skip backend
        if (Controls.getEffectiveMode() === 'car') {
            await this._findCarRoute(silent);
            this._isFindingRoute = false;
            this._showLoading(false);
            return;
        }

        const body = {
            start_lat: this.startCoords.lat,
            start_lng: this.startCoords.lng,
            end_lat: this.endCoords.lat,
            end_lng: this.endCoords.lng,
            departure_time: Controls.getDepartureISO(),
            shade_preference: Controls.shadePreference / 100,
            safety_preference: Controls.safetyPreference / 100,
            mode: Controls.getEffectiveMode(),
            include_transit: !!Controls.includeTransitRouting,
        };

        try {
            const resp = await this._apiFetch('/api/routes/shaded', {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify(body),
            });

            if (!resp.ok) {
                const err = await resp.json().catch(() => ({}));
                if (resp.status === 401 && this.authToken !== 'dev-bypass') {
                    this.authToken = null;
                    this.currentUser = null;
                    this.billingAccess = null;
                    localStorage.removeItem('wm-auth-token');
                    this._openAuthModal('signin');
                }
                if (resp.status === 402) {
                    this.billingAccess = { ...(this.billingAccess || {}), has_access: false };
                    this._updateAccountUI();
                    this._openAuthModal('account');
                }
                throw new Error(err.detail || 'Failed to find routes');
            }

            const data = await resp.json();
            this.selectedRouteIndex = 0;
            this.currentRoutes = data;

            this._displayRoutes(data.routes);
            this._showRouteCards(data.routes);
            this._buildMapTray(data.routes);
            this._showRoutePreview(data.routes[this.selectedRouteIndex] || data.routes[0]);
            if (Controls.showShadows) this._loadShadowOverlay();

            const activeRoute = data.routes[this.selectedRouteIndex] || data.routes[0];
            const transitIsFaster = data.transit_route && activeRoute && (data.transit_route.duration_min + 0.5 < activeRoute.duration_min);
            if (transitIsFaster && Controls.includeTransitRouting) {
                await this._showTransitComparison(data.transit_route, activeRoute);
            } else {
                document.getElementById('transit-comparison').classList.add('hidden');
            }

            const shadowTime = document.getElementById('shadow-time-section');
            if (shadowTime) shadowTime.classList.toggle('hidden', !Controls.showShadows);

            if (Controls.showBikeInfra) this.loadBikeInfra();

            if (!silent) this._showToast(data.routes.length + ' routes found', 'success');
            this._rememberTrip(Controls.mode || 'pedestrian');
        } catch (err) {
            console.error('Route error:', err);
            if (!silent) this._showToast(err.message || 'Error finding routes', 'error');
        } finally {
            this._isFindingRoute = false;
            this._showLoading(false);
        }
    },

    // ── Route Display ─────────────────────────────────────────
    _displayRoutes(routes) {
        const altPalette = ['#2563EB', '#7C3AED', '#EA580C', '#0F766E'];
        routes.forEach((route, idx) => {
            if (idx === this.selectedRouteIndex) {
                // Only use infra-aware coloring when we have enough OSM data to trust it
                const coverage = route.infra_coverage_percent ?? 0;
                const mode = Controls.getEffectiveMode();
                const useInfraLayer = (mode === 'pedestrian' || mode === 'transit') && coverage >= 30;
                useInfraLayer ? this._drawInfraAwareRoute(route, true) : this._drawShadedRoute(route, true);
            } else {
                const coords = route.polyline.map(c => ({ lat: c[1], lng: c[0] }));
                const tone = altPalette[idx % altPalette.length];
                const layer = new google.maps.Polyline({
                    path: coords,
                    strokeColor: tone,
                    strokeOpacity: 0.72,
                    strokeWeight: 5,
                    map: this.map,
                });
                layer.addListener('click', () => this._selectRoute(idx));
                this.routeLayers.push(layer);
            }
        });

        if (routes.length > 0) {
            const bounds = new google.maps.LatLngBounds();
            routes.forEach(r => r.polyline.forEach(c => bounds.extend({ lat: c[1], lng: c[0] })));
            const padding = window.innerWidth <= 768
                ? { bottom: window.innerHeight * 0.4, top: 50, left: 20, right: 20 }
                : { bottom: 60, top: 60, left: 400, right: 60 };
            this.map.fitBounds(bounds, padding);
        }
    },

    _drawShadedRoute(route, isPrimary) {
        const coords = route.polyline.map(c => ({ lat: c[1], lng: c[0] }));
        const activeColor = this._shadeColor((route.avg_shade_percent || 0) / 100);
        const halo = new google.maps.Polyline({
            path: coords,
            strokeColor: '#FFFFFF',
            strokeOpacity: isPrimary ? 0.92 : 0.68,
            strokeWeight: isPrimary ? 10 : 8,
            map: this.map,
        });
        const layer = new google.maps.Polyline({
            path: coords,
            strokeColor: isPrimary ? '#2563EB' : activeColor, // WalkMaps Primary Blue for active route
            strokeOpacity: isPrimary ? 0.96 : 0.78,
            strokeWeight: isPrimary ? 6 : 4,
            map: this.map,
            geodesic: true,
        });
        this.routeLayers.push(halo);
        this.routeLayers.push(layer);
    },

    _shadeColor(level) {
        if (level >= 0.8) return '#16A34A';
        if (level >= 0.5) return '#65A30D';
        if (level >= 0.2) return '#D97706';
        return '#DC2626';
    },

    // ── Infrastructure-Aware Route Rendering ──────────────────

    /**
     * Draw the primary/alt route with per-segment coloring:
     *   confirmed segment  → mode accent color (solid, highlighted)
     *   no-data segment    → neutral gray (route still shown, just not highlighted)
     * Falls back to _drawShadedRoute when no infra_segments data exists.
     */
    _drawInfraAwareRoute(route, isPrimary) {
        const infraSegments = route.infra_segments;
        const coords = route.polyline.map(c => ({ lat: c[1], lng: c[0] }));

        if (!infraSegments || infraSegments.length < 2) {
            this._drawShadedRoute(route, isPrimary);
            return;
        }

        // White halo behind entire route for legibility
        const halo = new google.maps.Polyline({
            path: coords,
            strokeColor: '#FFFFFF',
            strokeOpacity: isPrimary ? 0.92 : 0.68,
            strokeWeight: isPrimary ? 10 : 8,
            map: this.map,
        });
        this.routeLayers.push(halo);

        const mode = Controls.getEffectiveMode();
        const coveredColor = mode === 'cyclist' ? '#10B981'
            : mode === 'transit' ? '#7C3AED'
            : '#2563EB';

        const runs = this._splitIntoRuns(coords, infraSegments);
        for (const run of runs) {
            if (run.hasInfra) {
                // Confirmed OSM infrastructure — full accent color
                const line = new google.maps.Polyline({
                    path: run.coords,
                    strokeColor: coveredColor,
                    strokeOpacity: isPrimary ? 0.96 : 0.78,
                    strokeWeight: isPrimary ? 6 : 4,
                    map: this.map,
                    geodesic: true,
                });
                this.routeLayers.push(line);
            }
            // No OSM data segments: only the white halo shows (drawn above for full route)
            // — deliberately not rendered so confirmed sidewalk areas stand out
        }
    },

    /**
     * Split a parallel arrays (coords + infraSegments) into consecutive
     * runs of covered / uncovered points.  Adjacent runs share their
     * boundary point so the visual line is continuous.
     */
    _splitIntoRuns(coords, infraSegments) {
        if (!infraSegments || !infraSegments.length || coords.length < 2) {
            return [{ coords, hasInfra: true }];
        }

        const runs = [];
        let currentHasInfra = !!(infraSegments[0]?.has_infra);
        let currentCoords = [coords[0]];

        for (let i = 1; i < coords.length; i++) {
            const segInfra = !!(infraSegments[i]?.has_infra ?? currentHasInfra);
            if (segInfra !== currentHasInfra) {
                currentCoords.push(coords[i]); // bridge point for visual continuity
                if (currentCoords.length >= 2) {
                    runs.push({ coords: [...currentCoords], hasInfra: currentHasInfra });
                }
                currentCoords = [coords[i]];
                currentHasInfra = segInfra;
            } else {
                currentCoords.push(coords[i]);
            }
        }

        if (currentCoords.length >= 2) {
            runs.push({ coords: currentCoords, hasInfra: currentHasInfra });
        }

        return runs.length ? runs : [{ coords, hasInfra: true }];
    },

    /**
     * Returns a notice descriptor for this route's sidewalk data quality.
     * isUnreliable: true  → outside reliable OSM coverage zone; show disclaimer + plain route
     * isUnreliable: false → partial data; show infra chip but no drama
     * null                → well-covered; no notice needed
     */
    _getInfraWarning(route) {
        const coverage = route.infra_coverage_percent ?? 100;
        const label = this._infraModeLabel();
        const mode = Controls.getEffectiveMode();

        // Non-pedestrian modes don't show the sidewalk disclaimer
        if (mode !== 'pedestrian' && mode !== 'transit') return null;

        if (coverage >= 70) return null;

        // Below 30%: OSM data too sparse to be useful — show disclaimer, use plain routing
        if (coverage < 30) {
            return {
                level: 'notice',
                icon: 'map-pin-off',
                text: 'Outside major urban areas, walking directions may not follow sidewalks. Use marked crosswalks where available.',
                isUnreliable: true,
                percent: coverage,
            };
        }

        // 30–70%: partial coverage — note it but still color what we have
        return {
            level: 'notice',
            icon: 'info',
            text: `Some sections have no OSM ${label} data`,
            isUnreliable: false,
            percent: coverage,
        };
    },

    _infraModeLabel() {
        const mode = Controls.getEffectiveMode();
        if (mode === 'cyclist') return 'bike lane';
        if (mode === 'transit') return 'transit service';
        return 'sidewalk';
    },

    _selectRoute(idx) {
        this.selectedRouteIndex = idx;
        if (Controls.getEffectiveMode() === 'car' && this._carDirectionsRenderer) {
            this._carDirectionsRenderer.setRouteIndex(idx);
            document.querySelectorAll('.route-card').forEach((card, i) => {
                card.classList.toggle('selected', i === idx);
            });
            document.querySelectorAll('.map-tray-card').forEach((card, i) => {
                card.classList.toggle('selected', i === idx);
            });
            this._showCarRoutePreview(this.currentRoutes.routes[idx]);
            return;
        }
        this._clearRoutes();
        this._displayRoutes(this.currentRoutes.routes);
        document.querySelectorAll('.route-card').forEach((card, i) => {
            card.classList.toggle('selected', i === idx);
        });
        this._showRoutePreview(this.currentRoutes.routes[idx]);
        if (this.currentRoutes && this.currentRoutes.routes) {
            this._buildMapTray(this.currentRoutes.routes);
        }
    },

    _clearRoutes() {
        this.routeLayers.forEach(l => l.setMap(null));
        this.routeLayers = [];
        if (this.transitRouteLine) { this.transitRouteLine.setMap(null); this.transitRouteLine = null; }
        if (this._carDirectionsRenderer) { this._carDirectionsRenderer.setMap(null); }
        this._hideMapTray();
    },

    // ── Route Cards ───────────────────────────────────────────
    _showRouteCards(routes) {
        const container = document.getElementById('route-cards');
        const section = document.getElementById('results-section');
        container.innerHTML = '';
        section.classList.remove('hidden');

        routes.forEach((route, idx) => {
            // Car mode: simplified driving card
            if (Controls.getEffectiveMode() === 'car') {
                this._buildCarRouteCard(container, route, idx);
                return;
            }

            const card = document.createElement('div');
            card.className = `route-card ${route.route_type} ${idx === 0 ? 'selected' : ''} wm-enter`;

            const safety = route.safety_percent || 0;
            const comfort = Math.round(((route.avg_shade_percent || 0) + safety) / 2);
            const bikeScore = route.bike_score_percent || 0;
            const elevationGain = Math.round(route.elevation?.elevation_gain || 0);
            const routeReason = this._getRouteReason(route);

            // Infrastructure coverage stat and disclaimer
            const infraCoverage = route.infra_coverage_percent ?? (Controls.mode === 'cyclist' ? bikeScore : null);
            const infraWarning = this._getInfraWarning(route);
            const isUnreliable = infraWarning?.isUnreliable === true;
            const modeInfraIcon = Controls.mode === 'cyclist' ? 'bike' : Controls.mode === 'transit' ? 'train-front' : 'footprints';

            // Unreliable zone: drop infra stat entirely, show plain disclaimer
            const infraStat = (!isUnreliable && infraCoverage !== null)
                ? `<div class="route-stat"><i data-lucide="${modeInfraIcon}"></i><span class="value">${Number(infraCoverage).toFixed(0)}% ${this._infraModeLabel()}</span></div>`
                : '';
            const infraBanner = isUnreliable
                ? `<div class="route-infra-banner infra-notice"><i data-lucide="map-pin-off" style="width:12px;height:12px;flex-shrink:0;"></i><span>Outside major urban areas — walking directions may not follow sidewalks</span></div>`
                : (infraWarning
                    ? `<div class="route-infra-banner infra-${infraWarning.level}"><i data-lucide="${infraWarning.icon}" style="width:12px;height:12px;flex-shrink:0;"></i><span>${infraWarning.text}</span></div>`
                    : '');

            // Neighborhood context (from backend enrichment)
            const nb = (this.currentRoutes && this.currentRoutes.neighborhood) || {};
            const nbWalk = nb.walk_score != null ? `<div class="route-stat nb-stat"><i data-lucide="footprints"></i><span class="value">${nb.walk_score} walkability</span></div>` : '';
            const nbVibes = (nb.vibe_tags || []).length
                ? `<div class="route-card-vibes">${nb.vibe_tags.map(t => `<span class="vibe-tag-sm">${this._escapeHtml(t)}</span>`).join('')}</div>`
                : '';

            card.innerHTML = `
                <div class="route-card-top">
                    <div class="route-card-copy">
                        <div class="route-card-header">
                            <span class="route-card-name">${this._escapeHtml(route.name)}</span>
                            <span class="route-card-badge ${this._escapeHtml(route.route_type)}">${this._escapeHtml(route.route_type)}</span>
                        </div>
                        <p class="route-card-summary">${routeReason}</p>
                    </div>
                    <div class="route-card-eta">
                        <span class="route-card-time">${Math.round(route.duration_min)}</span>
                        <span class="route-card-time-unit">min</span>
                    </div>
                </div>
                <div class="route-card-stats">
                    <div class="route-stat"><i data-lucide="ruler"></i><span class="value">${this._formatDistance(route.distance_m)}</span></div>
                    <div class="route-stat"><i data-lucide="shield-check"></i><span class="value">${comfort}% comfort</span></div>
                    <div class="route-stat"><i data-lucide="cloud-sun"></i><span class="value">${route.avg_shade_percent.toFixed(0)}%</span></div>
                    <div class="route-stat"><i data-lucide="mountain"></i><span class="value">${elevationGain} m gain</span></div>
                    ${infraStat}
                    ${nbWalk}
                </div>
                ${nbVibes}
                ${infraBanner}
                <div class="route-card-meters">
                    <div class="route-meter">
                        <div class="route-meter-label"><span>Shade</span><strong>${route.avg_shade_percent.toFixed(0)}%</strong></div>
                        <div class="shade-bar-container"><div class="shade-bar" style="width:${route.avg_shade_percent}%"></div></div>
                    </div>
                    <div class="route-meter">
                        <div class="route-meter-label"><span>Safety</span><strong>${safety.toFixed(0)}%</strong></div>
                        <div class="safety-bar-container"><div class="safety-bar" style="width:${safety}%"></div></div>
                    </div>
                    ${(!isUnreliable && infraCoverage !== null) ? `
                    <div class="route-meter">
                        <div class="route-meter-label"><span>${Controls.mode === 'cyclist' ? 'Bike Infra' : Controls.mode === 'transit' ? 'Coverage' : 'Sidewalks'}</span><strong>${Number(infraCoverage).toFixed(0)}%</strong></div>
                        <div class="infra-bar-container"><div class="infra-bar infra-bar-good" style="width:${infraCoverage}%"></div></div>
                    </div>` : ''}
                </div>
                <div class="route-card-footer">
                    <span class="route-card-footer-note">Tap for full preview and live guidance</span>
                    <span class="route-card-footer-action">Preview</span>
                </div>
            `;

            card.addEventListener('click', () => this._selectRoute(idx));
            container.appendChild(card);

            // Staggered reveal so the results feel immediate but not abrupt.
            if (!(window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches)) {
                window.setTimeout(() => {
                    requestAnimationFrame(() => card.classList.add('wm-entered'));
                }, 30 + (idx * 60));
            } else {
                card.classList.add('wm-entered');
            }
        });

        if (window.lucide) lucide.createIcons();
    },

    // ── Transit Comparison ────────────────────────────────────
    async _showTransitComparison(transitRoute, walkRoute) {
        const el = document.getElementById('transit-comparison');
        const body = document.getElementById('transit-compare-body');
        if (!transitRoute || !transitRoute.duration_min) {
            el.classList.add('hidden');
            return;
        }

        const enrichedTransit = await this._enrichTransitWithMarta(transitRoute);

        const walkTime = walkRoute.duration_min;
        const transitTime = enrichedTransit.duration_min;
        const saved = walkTime - transitTime;

        let stepsHtml = '';
        if (enrichedTransit.steps && enrichedTransit.steps.length) {
            stepsHtml = '<div class="transit-steps">';
            enrichedTransit.steps.forEach(step => {
                const iconClass = step.travel_mode === 'WALKING' ? 'walk' :
                    (step.transit_vehicle === 'RAIL' || step.transit_vehicle === 'SUBWAY') ? 'rail' : 'bus';
                const iconName = iconClass === 'walk' ? 'footprints' : iconClass === 'rail' ? 'train-front' : 'bus';
                const lineColor = step.transit_color ? `#${step.transit_color}` : null;
                const swatch = lineColor ? `<span class="transit-line-swatch" style="background:${lineColor}"></span>` : '';
                const stopInfo = (step.departure_stop && step.arrival_stop)
                    ? `<div class="transit-step-stops">${step.departure_stop} → ${step.arrival_stop}</div>` : '';
                const lineName = step.transit_line
                    ? `<div class="transit-step-line-row">${swatch}<span class="transit-step-line">${step.transit_line}</span></div>` : '';
                const departArrive = step.departure_time && step.arrival_time
                    ? `<div class="transit-step-stops">${step.departure_time} → ${step.arrival_time}</div>`
                    : '';
                const realtime = step.realtime_wait ? `<div class="transit-step-stops">MARTA live: ${step.realtime_wait}</div>` : '';
                stepsHtml += `
                    <div class="transit-step">
                        <div class="transit-step-icon ${iconClass}"><i data-lucide="${iconName}" style="width:13px;height:13px;"></i></div>
                        <div class="transit-step-info">
                            ${lineName}<span class="transit-step-instr">${step.instruction || ''}</span>
                            ${stopInfo}
                            ${departArrive}
                            ${realtime}
                            <div class="transit-step-time">${step.duration || ''}${step.distance ? ' · ' + step.distance : ''}</div>
                        </div>
                    </div>`;
            });
            stepsHtml += '</div>';
        }

        body.innerHTML = `
            <div class="compare-stats">
                <div class="compare-stat"><i data-lucide="train-front" style="width:13px;height:13px;"></i> <span class="value">${Math.round(transitTime)} min</span></div>
                <div class="compare-stat"><i data-lucide="footprints" style="width:13px;height:13px;"></i> <span class="value">${Math.round(walkTime)} min</span></div>
                ${saved > 0 ? `<div class="compare-stat"><span class="saved">Save ${Math.round(saved)} min</span></div>` : ''}
            </div>
            ${stepsHtml}
        `;

        el.classList.remove('hidden');
        if (window.lucide) lucide.createIcons();
        el.onclick = null;
    },

    async _enrichTransitWithMarta(transitRoute) {
        try {
            const resp = await fetch('/api/marta/trains');
            if (!resp.ok) return transitRoute;
            const trains = await resp.json();
            if (!Array.isArray(trains) || !trains.length) return transitRoute;

            const steps = (transitRoute.steps || []).map(step => {
                if (!step.transit_vehicle || !step.transit_line || !step.departure_stop) return step;
                const line = String(step.transit_line || '').toUpperCase();
                const stop = String(step.departure_stop || '').toUpperCase().replace(' STATION', '').trim();
                const match = trains.find(t => {
                    const mLine = String(t.LINE || '').toUpperCase();
                    const mStop = String(t.STATION || '').toUpperCase().replace(' STATION', '').trim();
                    return mLine === line && (mStop.includes(stop) || stop.includes(mStop));
                });
                if (!match) return step;
                return { ...step, realtime_wait: `${match.DIRECTION} ${match.WAITING_TIME}` };
            });

            return { ...transitRoute, steps };
        } catch {
            return transitRoute;
        }
    },

    // ── Route Preview ─────────────────────────────────────────
    _showRoutePreview(route) {
        if (!route) return;
        const section = document.getElementById('preview-section');
        const summaryContainer = document.getElementById('preview-summary');
        const stepsContainer = document.getElementById('route-steps');
        section.classList.remove('hidden');

        const steps = this._generateSteps(route);
        const safety = route.safety_percent || 0;
        const elevationGain = Math.round(route.elevation?.elevation_gain || 0);
        const elevationLoss = Math.round(route.elevation?.elevation_loss || 0);
        const comfort = Math.round(((route.avg_shade_percent || 0) + safety) / 2);
        const routeReason = this._getRouteReason(route);
        const infraWarning = this._getInfraWarning(route);
        const isUnreliable = infraWarning?.isUnreliable === true;
        const infraBannerHtml = isUnreliable
            ? `<div class="preview-infra-banner infra-notice">
                <i data-lucide="map-pin-off" style="width:14px;height:14px;flex-shrink:0;"></i>
                <div>
                    <strong>Walking directions advisory</strong>
                    <span>Outside major urban areas, directions may not follow sidewalks. Use marked crosswalks where available.</span>
                </div>
               </div>`
            : (infraWarning
                ? `<div class="preview-infra-banner infra-${infraWarning.level}">
                    <i data-lucide="${infraWarning.icon}" style="width:14px;height:14px;flex-shrink:0;"></i>
                    <div>
                        <strong>Limited OSM data</strong>
                        <span>${infraWarning.text}</span>
                    </div>
                   </div>`
                : '');

        summaryContainer.innerHTML = `
            <div class="preview-hero">
                <div class="preview-hero-header">
                    <div>
                        <div class="preview-kicker">Selected Route</div>
                        <h3 class="preview-title">${this._escapeHtml(route.name)}</h3>
                        <p class="preview-subtitle">${routeReason}</p>
                    </div>
                    <div class="preview-hero-badge ${this._escapeHtml(route.route_type)}">${this._escapeHtml(route.route_type)}</div>
                </div>
                ${infraBannerHtml}
                <div class="preview-metric-grid">
                    <div class="preview-metric">
                        <span class="preview-metric-label">Travel Time</span>
                        <strong>${Math.round(route.duration_min)} min</strong>
                    </div>
                    <div class="preview-metric">
                        <span class="preview-metric-label">Distance</span>
                        <strong>${this._formatDistance(route.distance_m)}</strong>
                    </div>
                    <div class="preview-metric">
                        <span class="preview-metric-label">Shade Coverage</span>
                        <strong>${route.avg_shade_percent.toFixed(0)}%</strong>
                    </div>
                    <div class="preview-metric">
                        <span class="preview-metric-label">Safety</span>
                        <strong>${safety.toFixed(0)}%</strong>
                    </div>
                </div>
                <div class="preview-chip-grid">
                    <div class="preview-chip"><i data-lucide="sparkles"></i><span>${comfort}% comfort score</span></div>
                    <div class="preview-chip"><i data-lucide="cloud-sun"></i><span>${this._getShadeLabel(route.avg_shade_percent)}</span></div>
                    <div class="preview-chip"><i data-lucide="shield-check"></i><span>${this._getSafetyLabel(safety)}</span></div>
                    <div class="preview-chip"><i data-lucide="mountain"></i><span>${elevationGain} m up · ${elevationLoss} m down</span></div>
                    ${(!isUnreliable && route.infra_coverage_percent != null) ? `<div class="preview-chip"><i data-lucide="${Controls.mode === 'cyclist' ? 'bike' : 'footprints'}"></i><span>${Number(route.infra_coverage_percent).toFixed(0)}% ${this._infraModeLabel()}</span></div>` : ''}
                    ${(() => {
                const nb = (this.currentRoutes && this.currentRoutes.neighborhood) || {};
                let chips = '';
                if (nb.walk_score != null) chips += `<div class="preview-chip nb-chip"><i data-lucide="footprints"></i><span>Walk Score: ${nb.walk_score}</span></div>`;
                if (nb.pulse_score != null) chips += `<div class="preview-chip nb-chip"><i data-lucide="activity"></i><span>Pulse: ${nb.pulse_score}</span></div>`;
                return chips;
            })()}
                </div>
                ${(() => {
                const nb = (this.currentRoutes && this.currentRoutes.neighborhood) || {};
                if (nb.vibe_tags && nb.vibe_tags.length) {
                    return '<div class="preview-vibe-tags">' + nb.vibe_tags.map(t => `<span class="vibe-tag">${this._escapeHtml(t)}</span>`).join('') + '</div>';
                }
                return '';
            })()}
            </div>
        `;

        stepsContainer.innerHTML = '';

        steps.forEach((step, idx) => {
            const item = document.createElement('div');
            item.className = 'step-item';
            item.dataset.stepIndex = String(idx);
            item.innerHTML = `
                <div class="step-index">${String(idx + 1).padStart(2, '0')}</div>
                <div class="step-icon ${step.iconClass}"><i data-lucide="${step.lucideIcon || 'arrow-right'}" style="width:16px;height:16px;"></i></div>
                <div class="step-content">
                    <div class="step-row">
                        <div class="step-instruction">${step.instruction}</div>
                        <div class="step-distance">${step.distanceText || ''}</div>
                    </div>
                    <div class="step-detail">${step.detail}</div>
                </div>
            `;
            item.addEventListener('click', () => {
                if (step.lat && step.lng) {
                    this.map.panTo({ lat: step.lat, lng: step.lng });
                    this.map.setZoom(18);
                }
            });
            stepsContainer.appendChild(item);
        });
        if (window.lucide) lucide.createIcons();

        if (route.elevation && route.elevation.elevations) {
            this._drawElevationProfile(route.elevation);
        } else {
            document.getElementById('elevation-profile').innerHTML = '';
            document.getElementById('elevation-stats').innerHTML = '<span>Mostly flat route profile</span>';
        }

        this._highlightPreviewStep(0);
        section.scrollIntoView({ behavior: 'smooth', block: 'start' });
    },

    _generateSteps(route) {
        const poly = route.polyline;
        if (!poly || poly.length < 2) return [];

        if (route.directions_steps && route.directions_steps.length > 1) {
            const steps = route.directions_steps.map((step, i) => {
                const maneuver = step.maneuver || '';
                const { lucideIcon, iconClass } = this._maneuverToIcon(maneuver, i === 0);
                return {
                    lucideIcon,
                    iconClass,
                    instruction: step.instruction,
                    detail: step.duration_text || '',
                    distanceText: step.distance_text || '',
                    lat: step.lat,
                    lng: step.lng,
                    polylineIndex: Math.round(
                        (i / Math.max(route.directions_steps.length - 1, 1)) * (poly.length - 1)
                    ),
                };
            });

            const last = poly[poly.length - 1];
            steps.push({
                lucideIcon: 'map-pin', iconClass: 'arrive',
                instruction: 'Arrive at destination',
                detail: route.description || 'You have reached your destination.',
                distanceText: 'Finish',
                lat: last[1], lng: last[0],
                polylineIndex: poly.length - 1,
            });
            return steps;
        }

        const steps = [];
        const totalTime = route.duration_min;

        steps.push({
            lucideIcon: 'navigation', iconClass: 'depart',
            instruction: 'Start walking',
            detail: this._getRouteReason(route),
            distanceText: `${Math.round(totalTime)} min`,
            lat: poly[0][1], lng: poly[0][0],
            polylineIndex: 0,
        });

        const minAngle = 30;
        let accumDist = 0;

        for (let i = 1; i < poly.length - 1; i++) {
            const prev = new google.maps.LatLng(poly[i - 1][1], poly[i - 1][0]);
            const curr = new google.maps.LatLng(poly[i][1], poly[i][0]);
            const next = new google.maps.LatLng(poly[i + 1][1], poly[i + 1][0]);

            const segDist = google.maps.geometry.spherical.computeDistanceBetween(prev, curr);
            accumDist += segDist;
            if (accumDist < 30) continue;

            const h1 = google.maps.geometry.spherical.computeHeading(prev, curr);
            const h2 = google.maps.geometry.spherical.computeHeading(curr, next);
            const diff = ((h2 - h1) + 540) % 360 - 180;

            if (Math.abs(diff) > minAngle) {
                const direction = diff > 0 ? 'right' : 'left';
                const sharpness = Math.abs(diff) > 100 ? 'Sharp ' : (Math.abs(diff) > 60 ? '' : 'Slight ');
                steps.push({
                    lucideIcon: direction === 'right' ? 'corner-down-right' : 'corner-down-left',
                    iconClass: direction === 'right' ? 'turn-right' : 'turn-left',
                    instruction: `${sharpness}Turn ${direction}`,
                    detail: 'Stay on the highlighted route.',
                    distanceText: this._formatDistance(accumDist),
                    lat: poly[i][1], lng: poly[i][0],
                    polylineIndex: i,
                });
                accumDist = 0;
            }
        }

        const last = poly[poly.length - 1];
        steps.push({
            lucideIcon: 'map-pin', iconClass: 'arrive',
            instruction: 'Arrive at destination',
            detail: route.description || 'You are at your destination.',
            distanceText: 'Finish',
            lat: last[1], lng: last[0],
            polylineIndex: poly.length - 1,
        });

        return steps;
    },

    _maneuverToIcon(maneuver, isFirst) {
        if (isFirst) return { lucideIcon: 'navigation', iconClass: 'depart' };
        const map = {
            'turn-right': { lucideIcon: 'corner-down-right', iconClass: 'turn-right' },
            'turn-left': { lucideIcon: 'corner-down-left', iconClass: 'turn-left' },
            'slight-right': { lucideIcon: 'corner-down-right', iconClass: 'turn-right' },
            'slight-left': { lucideIcon: 'corner-down-left', iconClass: 'turn-left' },
            'sharp-right': { lucideIcon: 'corner-down-right', iconClass: 'turn-right' },
            'sharp-left': { lucideIcon: 'corner-down-left', iconClass: 'turn-left' },
            'uturn-right': { lucideIcon: 'refresh-cw', iconClass: 'turn-right' },
            'uturn-left': { lucideIcon: 'refresh-ccw', iconClass: 'turn-left' },
            'roundabout-right': { lucideIcon: 'rotate-cw', iconClass: 'turn-right' },
            'roundabout-left': { lucideIcon: 'rotate-ccw', iconClass: 'turn-left' },
            'ramp-right': { lucideIcon: 'corner-down-right', iconClass: 'turn-right' },
            'ramp-left': { lucideIcon: 'corner-down-left', iconClass: 'turn-left' },
            'fork-right': { lucideIcon: 'git-branch', iconClass: 'turn-right' },
            'fork-left': { lucideIcon: 'git-branch', iconClass: 'turn-left' },
            'ferry': { lucideIcon: 'ship', iconClass: 'transit' },
            'ferry-train': { lucideIcon: 'train-front', iconClass: 'transit' },
            'merge': { lucideIcon: 'arrow-up', iconClass: 'straight' },
            'straight': { lucideIcon: 'arrow-up', iconClass: 'straight' },
        };
        return map[maneuver] || { lucideIcon: 'arrow-up', iconClass: 'straight' };
    },

    _drawElevationProfile(elev) {
        const container = document.getElementById('elevation-profile');
        container.innerHTML = '';

        const canvas = document.createElement('canvas');
        canvas.width = container.clientWidth || 300;
        canvas.height = 60;
        container.appendChild(canvas);

        const ctx = canvas.getContext('2d');
        const data = elev.elevations || [];
        if (data.length < 2) return;

        const minE = elev.min_elevation || Math.min(...data);
        const maxE = elev.max_elevation || Math.max(...data);
        const range = maxE - minE || 1;
        const w = canvas.width, h = canvas.height;
        const padding = 4;

        const bgGrad = ctx.createLinearGradient(0, 0, 0, h);
        bgGrad.addColorStop(0, 'rgba(74, 222, 128, 0.15)');
        bgGrad.addColorStop(1, 'rgba(74, 222, 128, 0.02)');

        ctx.beginPath();
        ctx.moveTo(0, h);
        data.forEach((val, i) => {
            const x = (i / (data.length - 1)) * w;
            const y = h - padding - ((val - minE) / range) * (h - padding * 2);
            if (i === 0) ctx.moveTo(x, y);
            else ctx.lineTo(x, y);
        });
        ctx.lineTo(w, h);
        ctx.lineTo(0, h);
        ctx.fillStyle = bgGrad;
        ctx.fill();

        ctx.beginPath();
        data.forEach((val, i) => {
            const x = (i / (data.length - 1)) * w;
            const y = h - padding - ((val - minE) / range) * (h - padding * 2);
            if (i === 0) ctx.moveTo(x, y);
            else ctx.lineTo(x, y);
        });
        ctx.strokeStyle = '#4ADE80';
        ctx.lineWidth = 2;
        ctx.stroke();

        const statsEl = document.getElementById('elevation-stats');
        if (statsEl) {
            statsEl.innerHTML = `
                <span>↑ ${(elev.elevation_gain || 0).toFixed(0)}m gain</span>
                <span>↓ ${(elev.elevation_loss || 0).toFixed(0)}m loss</span>
                <span>Max: ${(maxE).toFixed(0)}m</span>
            `;
        }
    },

    _formatDistance(distanceM) {
        if (distanceM >= 1000) return `${(distanceM / 1000).toFixed(1)} km`;
        return `${Math.round(distanceM)} m`;
    },

    _getRouteReason(route) {
        if (Controls.mode === 'cyclist') {
            if (route.route_type === 'fastest') return 'Fastest bike ETA while still avoiding high-risk segments.';
            if (route.route_type === 'shadiest') return 'Maximizes shade and protected bike corridors where possible.';
            if (route.route_type === 'balanced') return 'Balanced bike route with safety, infra coverage, and comfort.';
        }
        if (route.route_type === 'fastest') return 'Fastest arrival with a tighter, more direct line.';
        if (route.route_type === 'shadiest') return 'Maximizes tree cover and thermal comfort on the way.';
        if (route.route_type === 'balanced') return 'Best tradeoff between speed, comfort, and route quality.';
        return route.description || 'Selected route optimized for your current preferences.';
    },

    _getShadeLabel(shadePercent) {
        if (shadePercent >= 75) return 'Mostly shaded';
        if (shadePercent >= 50) return 'Comfortable tree cover';
        if (shadePercent >= 30) return 'Mixed sun and shade';
        return 'Mostly exposed';
    },

    _getSafetyLabel(safetyPercent) {
        if (safetyPercent >= 80) return 'Higher-comfort corridor';
        if (safetyPercent >= 60) return 'Solid safety profile';
        if (safetyPercent >= 40) return 'Moderate safety profile';
        return 'Higher caution recommended';
    },

    _highlightPreviewStep(stepIndex) {
        document.querySelectorAll('.step-item').forEach((item) => {
            item.classList.toggle('active', Number(item.dataset.stepIndex) === stepIndex);
        });
    },

    // ── Car Navigation ─────────────────────────────────────────

    _findCarRoute(silent = false) {
        return new Promise((resolve) => {
            try {
                const directionsService = new google.maps.DirectionsService();
                const request = {
                    origin: new google.maps.LatLng(this.startCoords.lat, this.startCoords.lng),
                    destination: new google.maps.LatLng(this.endCoords.lat, this.endCoords.lng),
                    travelMode: google.maps.TravelMode.DRIVING,
                    provideRouteAlternatives: true,
                    unitSystem: google.maps.UnitSystem.METRIC,
                    drivingOptions: {
                        departureTime: new Date(Controls.getDepartureISO()),
                        trafficModel: google.maps.TrafficModel.BEST_GUESS,
                    },
                };

                directionsService.route(request, (result, status) => {
                    if (status !== 'OK') {
                        if (!silent) this._showToast(`Driving directions unavailable: ${status}`, 'error');
                        resolve();
                        return;
                    }

                    // Create renderer once; reuse on subsequent calls
                    if (!this._carDirectionsRenderer) {
                        this._carDirectionsRenderer = new google.maps.DirectionsRenderer({
                            suppressMarkers: true,
                            suppressInfoWindows: true,
                            polylineOptions: {
                                strokeColor: '#4285F4',
                                strokeWeight: 7,
                                strokeOpacity: 0.9,
                            },
                            alternateRoutePolylineOptions: {
                                strokeColor: '#1A73E8',
                                strokeWeight: 5,
                                strokeOpacity: 0.55,
                            },
                        });
                    }
                    this._carDirectionsRenderer.setMap(this.map);
                    this._carDirectionsRenderer.setDirections(result);
                    this._carDirectionsRenderer.setRouteIndex(0);

                    // Build route objects for cards + preview
                    const routes = result.routes.map((r, i) => this._parseCarRoute(r, i));
                    this.currentRoutes = { routes, source: 'google_directions_driving' };
                    this.selectedRouteIndex = 0;

                    const section = document.getElementById('results-section');
                    if (section) section.classList.remove('hidden');

                    this._showRouteCards(routes);
                    this._buildMapTray(routes);
                    this._showCarRoutePreview(routes[0]);
                    this._rememberTrip('car');

                    // Fit map to route bounds
                    const bounds = result.routes[0].bounds;
                    if (bounds) {
                        const padding = window.innerWidth <= 768
                            ? { bottom: window.innerHeight * 0.4, top: 50, left: 20, right: 20 }
                            : { bottom: 60, top: 60, left: 400, right: 60 };
                        this.map.fitBounds(bounds, padding);
                    }

                    if (!silent) this._showToast(`${routes.length} driving route${routes.length > 1 ? 's' : ''} found`, 'success');
                    resolve();
                });
            } catch (err) {
                console.error('Car route error:', err);
                if (!silent) this._showToast(err.message || 'Error finding driving route', 'error');
                resolve();
            }
        });
    },

    _parseCarRoute(gRoute, idx) {
        const leg = gRoute.legs[0];
        const totalDuration = leg.duration.value;
        const trafficDuration = leg.duration_in_traffic ? leg.duration_in_traffic.value : totalDuration;

        // Build [lng, lat] polyline from overview_path
        const polyline = (gRoute.overview_path || []).map(p => [p.lng(), p.lat()]);

        const directions_steps = leg.steps.map(step => ({
            instruction: this._stripHtmlTags(step.instructions || ''),
            distance_text: step.distance.text,
            distance_m: step.distance.value,
            duration_text: step.duration.text,
            maneuver: (step.maneuver || '').replace(/_/g, '-'),
            lat: step.start_location.lat(),
            lng: step.start_location.lng(),
        }));

        return {
            index: idx,
            name: gRoute.summary || `Route ${idx + 1}`,
            polyline,
            distance_m: leg.distance.value,
            duration_s: trafficDuration,
            duration_min: trafficDuration / 60,
            directions_steps,
            avg_shade_percent: 0,
            safety_percent: 0,
            infra_coverage_percent: null,
            route_type: 'driving',
            source: 'google_directions',
            elevation: { elevation_gain: 0, elevation_loss: 0 },
            _trafficDelayMin: Math.max(0, Math.round((trafficDuration - totalDuration) / 60)),
        };
    },

    _stripHtmlTags(html) {
        return html
            .replace(/<[^>]*>/g, ' ')
            .replace(/&amp;/g, '&').replace(/&lt;/g, '<').replace(/&gt;/g, '>')
            .replace(/&nbsp;/g, ' ').replace(/&quot;/g, '"')
            .replace(/\s+/g, ' ').trim();
    },

    _buildCarRouteCard(container, route, idx) {
        const card = document.createElement('div');
        card.className = `route-card driving ${idx === 0 ? 'selected' : ''}`;
        const trafficDelay = route._trafficDelayMin || 0;
        const trafficStat = trafficDelay > 0
            ? `<div class="route-stat traffic-delay"><i data-lucide="traffic-cone"></i><span class="value">+${trafficDelay} min traffic</span></div>`
            : `<div class="route-stat"><i data-lucide="check-circle-2"></i><span class="value">Light traffic</span></div>`;

        card.innerHTML = `
            <div class="route-card-top">
                <div class="route-card-copy">
                    <div class="route-card-header">
                        <span class="route-card-name">${this._escapeHtml(route.name)}</span>
                        <span class="route-card-badge driving">driving</span>
                    </div>
                    <p class="route-card-summary">Google Maps · fastest route</p>
                </div>
                <div class="route-card-eta">
                    <span class="route-card-time">${Math.round(route.duration_min)}</span>
                    <span class="route-card-time-unit">min</span>
                </div>
            </div>
            <div class="route-card-stats">
                <div class="route-stat"><i data-lucide="ruler"></i><span class="value">${this._formatDistance(route.distance_m)}</span></div>
                <div class="route-stat"><i data-lucide="car"></i><span class="value">Driving</span></div>
                ${trafficStat}
            </div>
            <div class="route-card-footer">
                <span class="route-card-footer-note">Powered by Google Maps</span>
                <span class="route-card-footer-action">Preview</span>
            </div>
        `;
        card.addEventListener('click', () => this._selectRoute(idx));
        container.appendChild(card);
        if (window.lucide) lucide.createIcons();
    },

    _showCarRoutePreview(route) {
        if (!route) return;
        const section = document.getElementById('preview-section');
        const summaryContainer = document.getElementById('preview-summary');
        const stepsContainer = document.getElementById('route-steps');
        section.classList.remove('hidden');

        const trafficDelay = route._trafficDelayMin || 0;
        const trafficChip = trafficDelay > 0
            ? `<div class="preview-chip"><i data-lucide="traffic-cone"></i><span>+${trafficDelay} min in traffic</span></div>`
            : `<div class="preview-chip"><i data-lucide="check-circle-2"></i><span>Light traffic</span></div>`;

        summaryContainer.innerHTML = `
            <div class="preview-hero">
                <div class="preview-hero-header">
                    <div>
                        <div class="preview-kicker">Driving Route</div>
                        <h3 class="preview-title">${this._escapeHtml(route.name)}</h3>
                        <p class="preview-subtitle">Turn-by-turn driving directions via Google Maps</p>
                    </div>
                    <div class="preview-hero-badge driving">driving</div>
                </div>
                <div class="preview-metric-grid">
                    <div class="preview-metric">
                        <span class="preview-metric-label">Travel Time</span>
                        <strong>${Math.round(route.duration_min)} min</strong>
                    </div>
                    <div class="preview-metric">
                        <span class="preview-metric-label">Distance</span>
                        <strong>${this._formatDistance(route.distance_m)}</strong>
                    </div>
                </div>
                <div class="preview-chip-grid">
                    ${trafficChip}
                    <div class="preview-chip"><i data-lucide="car"></i><span>Google Maps Navigation</span></div>
                </div>
            </div>
        `;

        stepsContainer.innerHTML = '';
        const steps = this._generateSteps(route);
        steps.forEach((step, idx) => {
            const item = document.createElement('div');
            item.className = 'step-item';
            item.dataset.stepIndex = String(idx);
            item.innerHTML = `
                <div class="step-index">${String(idx + 1).padStart(2, '0')}</div>
                <div class="step-icon ${step.iconClass}"><i data-lucide="${step.lucideIcon || 'arrow-right'}" style="width:16px;height:16px;"></i></div>
                <div class="step-content">
                    <div class="step-row">
                        <div class="step-instruction">${step.instruction}</div>
                        <div class="step-distance">${step.distanceText || ''}</div>
                    </div>
                    <div class="step-detail">${step.detail}</div>
                </div>
            `;
            item.addEventListener('click', () => {
                if (step.lat && step.lng) {
                    this.map.panTo({ lat: step.lat, lng: step.lng });
                    this.map.setZoom(17);
                }
            });
            stepsContainer.appendChild(item);
        });

        document.getElementById('elevation-profile').innerHTML = '';
        document.getElementById('elevation-stats').innerHTML = '<span>Driving route — elevation profile not available</span>';

        if (window.lucide) lucide.createIcons();
        this._highlightPreviewStep(0);
        section.scrollIntoView({ behavior: 'smooth', block: 'start' });
    },

    // ── On-Map Route Tray ──────────────────────────────────────

    _buildMapTray(routes) {
        const tray = document.getElementById('map-route-tray');
        const scroll = document.getElementById('map-tray-scroll');
        if (!tray || !scroll) return;

        if (!this._shouldShowMapTray()) {
            this._hideMapTray();
            return;
        }

        scroll.innerHTML = '';
        routes.forEach((route, idx) => {
            const card = document.createElement('div');
            const routeClass = route.route_type || '';
            card.className = `map-tray-card ${routeClass} ${idx === this.selectedRouteIndex ? 'selected' : ''}`;

            const comfort = Math.round(((route.avg_shade_percent || 0) + (route.safety_percent || 0)) / 2);
            const trafficDelay = route._trafficDelayMin || 0;

            card.innerHTML = `
                <div class="map-tray-card-top">
                    <span class="map-tray-card-name">${this._escapeHtml(route.name)}</span>
                    <div class="map-tray-card-eta">
                        <span class="map-tray-card-time">${Math.round(route.duration_min)}</span>
                        <span class="map-tray-card-unit">min</span>
                    </div>
                </div>
                <div class="map-tray-card-stats">
                    <span class="map-tray-stat"><i data-lucide="ruler" style="width:11px;height:11px;"></i>${this._formatDistance(route.distance_m)}</span>
                    ${routeClass !== 'driving' ? `<span class="map-tray-stat"><i data-lucide="sparkles" style="width:11px;height:11px;"></i>${comfort}% comfort</span>` : ''}
                    ${trafficDelay > 0 ? `<span class="map-tray-stat" style="color:var(--accent-amber)"><i data-lucide="traffic-cone" style="width:11px;height:11px;"></i>+${trafficDelay}m</span>` : ''}
                </div>
                <button class="map-tray-expand" title="View full preview" aria-label="Expand route preview">
                    <i data-lucide="chevrons-up" style="width:14px;height:14px;"></i>
                </button>
            `;

            card.addEventListener('click', (e) => {
                if (!e.target.closest('.map-tray-expand')) this._selectRoute(idx);
            });

            card.querySelector('.map-tray-expand').addEventListener('click', (e) => {
                e.stopPropagation();
                this._selectRoute(idx);
                const sidebar = document.getElementById('sidebar');
                const preview = document.getElementById('preview-section');
                if (window.innerWidth <= 768 && sidebar) sidebar.classList.add('open');
                if (preview) preview.scrollIntoView({ behavior: 'smooth', block: 'start' });
            });

            scroll.appendChild(card);
        });

        if (window.lucide) lucide.createIcons();
        tray.classList.add('visible');
        document.body.classList.add('tray-visible');
    },

    _shouldShowMapTray() {
        const sidebar = document.getElementById('sidebar');
        if (window.innerWidth <= 768) {
            // On mobile, only show the tray when the bottom-sheet sidebar isn't fully open.
            return !(sidebar && sidebar.classList.contains('open'));
        }
        // On desktop, tray is the "map-first" alternative when the sidebar is collapsed.
        return document.body.classList.contains('sidebar-collapsed');
    },

    updateMapTrayVisibility() {
        const routes = this.currentRoutes?.routes;
        if (!routes || !routes.length) {
            this._hideMapTray();
            return;
        }
        if (this._shouldShowMapTray()) this._buildMapTray(routes);
        else this._hideMapTray();
    },

    _hideMapTray() {
        const tray = document.getElementById('map-route-tray');
        if (tray) tray.classList.remove('visible');
        document.body.classList.remove('tray-visible');
    },
};
