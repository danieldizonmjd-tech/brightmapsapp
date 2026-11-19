/**
 * layers.js — Shadow, crime, bike infra, transit, avoid areas, trails mixin
 */

export const LayersMixin = {
    // ── Shared bbox safety guard ──────────────────────────────
    _bboxSafe(maxDelta = 0.3) {
        const bounds = this.map && this.map.getBounds();
        if (!bounds) return false;
        const ne = bounds.getNorthEast(), sw = bounds.getSouthWest();
        return (ne.lat() - sw.lat()) <= maxDelta && (ne.lng() - sw.lng()) <= maxDelta;
    },

    // ── Shadow Overlay ────────────────────────────────────────
    async _loadShadowOverlay() {
        if (!this.currentRoutes) return;
        if (!this._bboxSafe(0.3)) return;
        const bounds = this.map.getBounds();
        if (!bounds) return;
        const ne = bounds.getNorthEast(), sw = bounds.getSouthWest();
        // Bucket time so "auto time" doesn't trigger a new request every second.
        const rawTime = Controls.getDepartureISO();
        const d = new Date(rawTime);
        if (!Number.isFinite(d.getTime())) return;
        d.setSeconds(0, 0);
        d.setMinutes(Math.floor(d.getMinutes() / 5) * 5);
        const time = d.toISOString();

        const reqKey = `${sw.lat().toFixed(4)},${sw.lng().toFixed(4)},${ne.lat().toFixed(4)},${ne.lng().toFixed(4)}|${time.slice(0, 16)}`;
        if (this._shadowLastKey === reqKey && this.shadowLayer) return;

        clearTimeout(this._shadowDebounceTimer);
        this._shadowDebounceTimer = window.setTimeout(() => this._fetchShadowOverlay(reqKey, sw, ne, time), 220);
    },

    async _fetchShadowOverlay(reqKey, sw, ne, time) {
        this._shadowPendingKey = reqKey;
        if (this._shadowAbort) this._shadowAbort.abort();
        this._shadowAbort = new AbortController();

        try {
            const params = new URLSearchParams({
                south: sw.lat().toFixed(4), west: sw.lng().toFixed(4),
                north: ne.lat().toFixed(4), east: ne.lng().toFixed(4), time,
            });
            const resp = await fetch(`/api/shadow-map?${params}`, { signal: this._shadowAbort.signal });
            if (!resp.ok) return;
            const geo = await resp.json();
            if (this._shadowPendingKey !== reqKey) return;
            this._drawShadows(geo);
            this._shadowLastKey = reqKey;
        } catch (err) {
            if (err?.name === 'AbortError') return;
            console.error('Shadow map error:', err);
        }
    },

    _drawShadows(geojson) {
        if (this.shadowLayer) this.shadowLayer.setMap(null);
        this.shadowLayer = new google.maps.Data({ map: this.map });
        this.shadowLayer.addGeoJson(geojson);
        this.shadowLayer.setStyle((feature) => {
            if (feature.getProperty('type') === 'shadow') {
                return { fillColor: '#3B82F6', fillOpacity: 0.35, strokeColor: '#2563EB', strokeWeight: 0.5, strokeOpacity: 0.3 };
            }
            return { visible: false };
        });
    },

    async updateShadowPreview(hour) {
        if (!this._bboxSafe(0.3)) return;
        const today = new Date();
        today.setHours(Math.floor(hour), Math.round((hour % 1) * 60), 0);
        const bounds = this.map.getBounds();
        if (!bounds) return;
        const ne = bounds.getNorthEast(), sw = bounds.getSouthWest();
        const params = new URLSearchParams({
            south: sw.lat().toFixed(4), west: sw.lng().toFixed(4),
            north: ne.lat().toFixed(4), east: ne.lng().toFixed(4),
            time: today.toISOString(),
        });
        try {
            if (this._shadowAbort) this._shadowAbort.abort();
            this._shadowAbort = new AbortController();
            const resp = await fetch(`/api/shadow-map?${params}`, { signal: this._shadowAbort.signal });
            if (!resp.ok) return;
            this._drawShadows(await resp.json());
        } catch (err) {
            if (err?.name === 'AbortError') return;
            console.error('Shadow update error:', err);
        }
    },

    // ── Crime Heatmap ─────────────────────────────────────────
    async loadCrimeHeatmap() {
        if (!this._bboxSafe(0.3)) return;
        const bounds = this.map.getBounds();
        if (!bounds) return;
        const ne = bounds.getNorthEast(), sw = bounds.getSouthWest();

        try {
            const params = new URLSearchParams({
                south: sw.lat().toFixed(4), west: sw.lng().toFixed(4),
                north: ne.lat().toFixed(4), east: ne.lng().toFixed(4),
            });
            const resp = await fetch(`/api/crime-heatmap?${params}`);
            if (!resp.ok) return;
            const data = await resp.json();
            this._drawCrimeHeatmap(data);
        } catch (err) { console.error('Crime heatmap error:', err); }
    },

    _drawCrimeHeatmap(data) {
        this.clearCrimeHeatmap();

        const grid = data.grid || [];
        const bounds = data.bounds;
        if (!bounds) return;

        this.crimeHeatmapLayer = [];
        const latStep = (bounds.north - bounds.south) / data.grid_size;
        const lngStep = (bounds.east - bounds.west) / data.grid_size;
        // Approximate radius in meters roughly covering cell
        const radius = Math.max(latStep, lngStep) * 111000 / 2;

        for (let r = 0; r < grid.length; r++) {
            for (let c = 0; c < grid[r].length; c++) {
                const score = grid[r][c];
                if (score < 0.1) continue;
                
                const intensity = Math.min(score, 1);
                const lat = bounds.south + (r + 0.5) * latStep;
                const lng = bounds.west + (c + 0.5) * lngStep;

                // Color ramp: Yellow -> Orange -> Deep Red based on severity/intensity
                const red = intensity > 0.6 ? 220 : (intensity > 0.2 ? 249 : 252);
                const green = intensity > 0.6 ? 38 : (intensity > 0.2 ? 115 : 211);
                const blue = intensity > 0.6 ? 38 : (intensity > 0.2 ? 22 : 77);
                const color = `rgb(${red},${green},${blue})`;

                const circle = new google.maps.Circle({
                    center: { lat, lng },
                    radius: radius,
                    fillColor: color,
                    fillOpacity: 0.15 + intensity * 0.25,
                    strokeColor: color,
                    strokeOpacity: 0.3,
                    strokeWeight: 0,
                    map: this.map,
                    clickable: false,
                });
                this.crimeHeatmapLayer.push(circle);
            }
        }

        document.querySelector('.crime-legend')?.classList.add('visible');
    },

    clearCrimeHeatmap() {
        if (this.crimeHeatmapLayer) {
            this.crimeHeatmapLayer.forEach(c => c.setMap(null));
            this.crimeHeatmapLayer = null;
        }
        document.querySelector('.crime-legend')?.classList.remove('visible');
    },

    // ── Bike Infrastructure ───────────────────────────────────
    async loadBikeInfra() {
        if (!this._bboxSafe(0.3)) return;
        const bounds = this.map.getBounds();
        if (!bounds) return;
        const ne = bounds.getNorthEast(), sw = bounds.getSouthWest();

        try {
            const params = new URLSearchParams({
                south: sw.lat().toFixed(4), west: sw.lng().toFixed(4),
                north: ne.lat().toFixed(4), east: ne.lng().toFixed(4),
            });
            const resp = await fetch(`/api/bike-infra?${params}`);
            if (!resp.ok) return;
            this._drawBikeInfra(await resp.json());
        } catch (err) { console.error('Bike infra error:', err); }
    },

    _drawBikeInfra(geojson) {
        this.clearBikeInfra();
        const colors = { protected_lane: '#10B981', bike_trail: '#34D399', bike_lane: '#F59E0B', bike_path: '#F97316', shared_lane: '#EF4444' };
        const weights = { protected_lane: 6, bike_trail: 4, bike_lane: 4, bike_path: 3, shared_lane: 3 };
        const labels = { protected_lane: 'Protected Lane', bike_trail: 'Bike Trail', bike_lane: 'Bike Lane', bike_path: 'Bike Path', shared_lane: 'Shared Lane' };

        this.bikeInfraLayer = new google.maps.Data({ map: this.map });
        this.bikeInfraLayer.addGeoJson(geojson);
        this.bikeInfraLayer.setStyle((feature) => {
            const type = feature.getProperty('infra_type');
            return {
                strokeColor: colors[type] || '#888',
                strokeWeight: weights[type] || 3,
                strokeOpacity: type === 'protected_lane' ? 1.0 : 0.85,
                zIndex: type === 'protected_lane' ? 3 : type === 'bike_trail' ? 2 : 1,
            };
        });

        const info = new google.maps.InfoWindow();
        this.bikeInfraLayer.addListener('click', (event) => {
            const type = event.feature.getProperty('infra_type');
            const name = event.feature.getProperty('name');
            const color = colors[type] || '#888';
            info.setContent(`<div class="custom-info-window">
                <div class="ciw-header">
                    <span class="ciw-dot" style="background:${color};"></span>
                    <b>${labels[type] || type}</b>
                </div>
                ${name ? `<div class="ciw-body">${name}</div>` : ''}
            </div>`);
            info.setPosition(event.latLng);
            info.open(this.map);
        });

        this.bikeInfraLayer.addListener('mouseover', (event) => {
            const type = event.feature.getProperty('infra_type');
            this.bikeInfraLayer.overrideStyle(event.feature, {
                strokeOpacity: 1,
                strokeWeight: (weights[type] || 3) + 2,
            });
        });

        this.bikeInfraLayer.addListener('mouseout', (event) => {
            this.bikeInfraLayer.revertStyle(event.feature);
        });
    },

    clearBikeInfra() {
        if (this.bikeInfraLayer) { this.bikeInfraLayer.setMap(null); this.bikeInfraLayer = null; }
    },

    // ── Transit Nearby ────────────────────────────────────────
    async loadTransitNearby(lat, lng) {
        if (!lat || !lng) {
            if (!this.map || !this.map.getCenter()) return;
            lat = this.map.getCenter().lat();
            lng = this.map.getCenter().lng();
        }

        try {
            const [transitResp, martaResp] = await Promise.all([
                fetch(`/api/transit-nearby?lat=${lat}&lng=${lng}&radius=2000`),
                fetch('/api/marta/trains')
            ]);
            if (!transitResp.ok) return;
            const data = await transitResp.json();
            let martaTrains = [];
            if (martaResp.ok) { try { martaTrains = await martaResp.json(); } catch (e) { } }
            this._displayTransitStops(data.stops, martaTrains);
            this._drawTransitMarkers(data.stops);
        } catch (err) { console.error('Transit error:', err); }
    },

    _displayTransitStops(stops, martaTrains = []) {
        const container = document.getElementById('transit-list');
        if (!stops.length) { container.innerHTML = '<p class="hint-text">No transit stops found nearby.</p>'; return; }

        container.innerHTML = '';
        stops.slice(0, 15).forEach(stop => {
            const iconClass = stop.type.includes('rail') ? 'rail' : stop.type.includes('tram') ? 'tram' : 'bus';
            const iconName = iconClass === 'rail' ? 'train-front' : iconClass === 'tram' ? 'train-front' : 'bus';

            let liveHtml = '';
            if (stop.type.includes('rail') && martaTrains.length) {
                const nameUpper = stop.name.toUpperCase();
                const matched = martaTrains.filter(t => {
                    const mn = t.STATION.replace(' STATION', '').trim();
                    return nameUpper.includes(mn) || mn.includes(nameUpper);
                });
                if (matched.length) {
                    const esc = v => App._escapeHtml(v || '');
                    liveHtml = '<div class="live-arrivals">' +
                        matched.slice(0, 3).map(t =>
                            `<span class="marta-pill ${esc(t.LINE).toLowerCase()}">${esc(t.LINE)} ${esc(t.DIRECTION)} - ${esc(t.WAITING_TIME)}</span>`
                        ).join('') + '</div>';
                }
            }

            const div = document.createElement('div');
            div.className = 'transit-stop';
            div.innerHTML = `
                <div class="transit-icon ${iconClass}"><i data-lucide="${iconName}" style="width:16px;height:16px;"></i></div>
                <div class="transit-info">
                    <div class="transit-name">${this._escapeHtml(stop.name)}</div>
                    <div class="transit-meta"><span>${this._escapeHtml(stop.type.replace('_', ' '))}</span>${stop.routes ? `<span>Routes: ${this._escapeHtml(stop.routes)}</span>` : ''}</div>
                    ${liveHtml}
                </div>
                <div class="transit-distance">${stop.distance_m}m</div>
            `;
            div.addEventListener('click', () => { this.map.panTo({ lat: stop.lat, lng: stop.lng }); this.map.setZoom(16); });
            container.appendChild(div);
        });
    },

    _drawTransitMarkers(stops) {
        this.transitMarkers.forEach(m => m.setMap(null));
        this.transitMarkers = [];

        stops.forEach(stop => {
            const iconClass = stop.type.includes('rail') ? 'rail' : stop.type.includes('tram') ? 'tram' : 'bus';
            const iconName = iconClass === 'rail' ? 'train-front' : iconClass === 'tram' ? 'train-front' : 'bus';
            const html = `<div class="custom-marker"><div class="transit-marker-icon ${iconClass}">
                <i data-lucide="${iconName}"></i>
            </div></div>`;
            const marker = new CustomMarker({ lat: stop.lat, lng: stop.lng }, this.map, html, -14, -28);
            const info = new google.maps.InfoWindow({
                content: `<div class="custom-info-window">
                    <div class="ciw-header"><b>${this._escapeHtml(stop.name)}</b></div>
                    <div class="ciw-body">
                        <div>${this._escapeHtml(stop.type.replace('_', ' '))}</div>
                        <div class="ciw-meta">${stop.distance_m}m away</div>
                    </div>
                </div>`
            });
            marker.onClick = () => { info.setPosition({ lat: stop.lat, lng: stop.lng }); info.open(this.map); };
            this.transitMarkers.push(marker);
        });
        
        if (window.lucide) {
            lucide.createIcons();
        }
    },

    clearTransitMarkers() {
        this.transitMarkers.forEach(m => m.setMap(null));
        this.transitMarkers = [];
    },

    // ── Scooters Nearby ──────────────────────────────────────────────────────────
    async loadScootersNearby(lat, lng) {
        if (!lat || !lng) {
            if (!this.map || !this.map.getCenter()) return;
            lat = this.map.getCenter().lat();
            lng = this.map.getCenter().lng();
        }

        try {
            const resp = await fetch(`/api/scooters/nearby?lat=${lat}&lon=${lng}&radius=1500`);
            if (!resp.ok) return;
            const data = await resp.json();
            this._drawScooterMarkers(data.features || []);
        } catch (err) {
            console.error('Scooters error:', err);
        }
    },

    _drawScooterMarkers(features) {
        if (!this.scooterMarkers) this.scooterMarkers = [];
        this.clearScooterMarkers();

        features.forEach(feature => {
            const [lng, lat] = feature.geometry.coordinates;
            const props = feature.properties;
            
            // Color based on brand if possible
            let bg = "#000";
            let fg = "#fff";
            if (props.brand === "Lime") { bg = "#00FF00"; fg = "#000"; }
            else if (props.brand === "Spin") { bg = "#FF5400"; fg = "#fff"; }
            else if (props.brand === "Bird") { bg = "#00EDFF"; fg = "#000"; }
            
            // Render a scooter icon
            const html = `<div class="custom-marker"><div class="scooter-marker-icon" style="background:${bg};color:${fg};">
                <i data-lucide="zap"></i>
            </div></div>`;
            const marker = new CustomMarker({ lat, lng }, this.map, html, -14, -28);

            const info = new google.maps.InfoWindow({
                content: `<div class="custom-info-window">
                    <div class="ciw-header">
                        <span class="ciw-dot" style="background:${bg};"></span>
                        <b>${this._escapeHtml(props.brand)} Scooter</b>
                    </div>
                    <div class="ciw-body">
                        <div>Battery: <strong>${props.battery}%</strong></div>
                    </div>
                </div>`
            });
            
            marker.onClick = () => {
                info.setPosition({ lat, lng });
                info.open(this.map);
            };
            
            this.scooterMarkers.push(marker);
        });
        
        // Re-initialize lucide icons for new DOM elements
        if (window.lucide) {
            lucide.createIcons();
        }
    },

    clearScooterMarkers() {
        if (this.scooterMarkers) {
            this.scooterMarkers.forEach(m => m.setMap(null));
            this.scooterMarkers = [];
        }
    },

    setTransitNetworkVisible(visible) {
        if (!this.map || !window.google?.maps?.TransitLayer) return;
        if (!this.transitNetworkLayer) {
            this.transitNetworkLayer = new google.maps.TransitLayer();
        }
        this.transitNetworkLayer.setMap(visible ? this.map : null);
    },

    setTrailsVisible(visible) {
        if (!this.map || !window.google?.maps?.BicyclingLayer) return;
        if (!this.trailsLayer) {
            this.trailsLayer = new google.maps.BicyclingLayer();
        }
        this.trailsLayer.setMap(visible ? this.map : null);
    },

    async loadAvoidAreas() {
        if (!this._bboxSafe(0.3)) return;
        const bounds = this.map.getBounds();
        if (!bounds) return;
        const ne = bounds.getNorthEast();
        const sw = bounds.getSouthWest();
        try {
            const params = new URLSearchParams({
                south: sw.lat().toFixed(4), west: sw.lng().toFixed(4),
                north: ne.lat().toFixed(4), east: ne.lng().toFixed(4),
            });
            const resp = await fetch(`/api/crime-heatmap?${params}`);
            if (!resp.ok) return;
            const data = await resp.json();
            this._drawAvoidAreas(data);
        } catch (err) {
            console.error('Avoid areas error:', err);
        }
    },

    _drawAvoidAreas(data) {
        this.clearAvoidAreas();
        this.avoidAreasLayer = [];
        (data.hotspots || []).forEach((spot) => {
            const c = new google.maps.Circle({
                center: { lat: spot.lat, lng: spot.lng },
                radius: Math.max(130, (spot.radius_m || 150)),
                fillColor: '#DC2626',
                fillOpacity: 0.22,
                strokeColor: '#B91C1C',
                strokeOpacity: 0.55,
                strokeWeight: 1,
                clickable: false,
                map: this.map,
            });
            this.avoidAreasLayer.push(c);
        });
    },

    clearAvoidAreas() {
        if (!this.avoidAreasLayer) return;
        this.avoidAreasLayer.forEach((c) => c.setMap(null));
        this.avoidAreasLayer = null;
    },

    // ── Neighborhood Intel ────────────────────────────────────
    async loadNeighborhoodIntel(lat, lng) {
        if (!lat || !lng) {
            if (!this.map || !this.map.getCenter()) return;
            lat = this.map.getCenter().lat();
            lng = this.map.getCenter().lng();
        }

        const panel = document.getElementById('neighborhood-panel');
        if (panel) panel.innerHTML = '<p class="hint-text">Loading neighborhood data…</p>';

        try {
            const resp = await fetch(`/api/neighborhood/profile?lat=${lat}&lng=${lng}`);
            if (!resp.ok) throw new Error('Failed to fetch neighborhood profile');
            const data = await resp.json();
            this._renderNeighborhoodPanel(data);
            this._drawNeighborhoodOverlay(data, lat, lng);
        } catch (err) {
            console.error('Neighborhood error:', err);
            if (panel) panel.innerHTML = '<p class="hint-text">Could not load neighborhood data.</p>';
        }
    },

    _renderNeighborhoodPanel(data) {
        const panel = document.getElementById('neighborhood-panel');
        if (!panel) return;

        const vibe = data.vibe || {};
        const census = data.census || {};
        const walk = data.walkability || {};

        const vibeTags = (vibe.tags || []).map(t =>
            `<span class="vibe-tag">${this._escapeHtml(t)}</span>`
        ).join('');

        const pulseScore = vibe.pulse_score != null ? vibe.pulse_score : '—';
        const walkScore = walk.score != null ? walk.score : '—';
        const walkDesc = walk.description || '';

        const pop = census.total_population ? census.total_population.toLocaleString() : '—';
        const income = census.median_household_income ? '$' + census.median_household_income.toLocaleString() : '—';
        const medAge = census.median_age || '—';
        const rent = census.median_gross_rent ? '$' + census.median_gross_rent.toLocaleString() : '—';
        const homeVal = census.median_home_value ? '$' + census.median_home_value.toLocaleString() : '—';

        const commuteWalk = census.commute_walk_pct != null ? census.commute_walk_pct.toFixed(1) + '%' : '—';
        const commuteBike = census.commute_bike_pct != null ? census.commute_bike_pct.toFixed(1) + '%' : '—';
        const commuteTransit = census.commute_transit_pct != null ? census.commute_transit_pct.toFixed(1) + '%' : '—';

        const eduPct = census.edu_bachelors_plus_pct != null ? census.edu_bachelors_plus_pct.toFixed(0) + '%' : '—';
        const renterPct = census.renter_pct != null ? census.renter_pct.toFixed(0) + '%' : '—';

        panel.innerHTML = `
            <div class="nb-scores">
                <div class="nb-score-card">
                    <div class="nb-score-value">${walkScore}</div>
                    <div class="nb-score-label">Walk Score</div>
                    <div class="nb-score-desc">${this._escapeHtml(walkDesc)}</div>
                </div>
                <div class="nb-score-card">
                    <div class="nb-score-value">${pulseScore}</div>
                    <div class="nb-score-label">Pulse Score</div>
                    <div class="nb-score-desc">Overall neighborhood vitality</div>
                </div>
            </div>
            ${vibeTags ? `<div class="nb-vibe-tags">${vibeTags}</div>` : ''}
            <div class="nb-stats-grid">
                <div class="nb-stat"><span class="nb-stat-label">Population</span><strong>${pop}</strong></div>
                <div class="nb-stat"><span class="nb-stat-label">Median Age</span><strong>${medAge}</strong></div>
                <div class="nb-stat"><span class="nb-stat-label">Income</span><strong>${income}</strong></div>
                <div class="nb-stat"><span class="nb-stat-label">Rent</span><strong>${rent}</strong></div>
                <div class="nb-stat"><span class="nb-stat-label">Home Value</span><strong>${homeVal}</strong></div>
                <div class="nb-stat"><span class="nb-stat-label">Bachelor's+</span><strong>${eduPct}</strong></div>
            </div>
            <div class="nb-commute">
                <div class="nb-commute-label">Commute Mode Share</div>
                <div class="nb-commute-bars">
                    <div class="nb-commute-item"><i data-lucide="footprints"></i><span>Walk ${commuteWalk}</span></div>
                    <div class="nb-commute-item"><i data-lucide="bike"></i><span>Bike ${commuteBike}</span></div>
                    <div class="nb-commute-item"><i data-lucide="train-front"></i><span>Transit ${commuteTransit}</span></div>
                    <div class="nb-commute-item"><i data-lucide="home"></i><span>Renters ${renterPct}</span></div>
                </div>
            </div>
        `;
        if (window.lucide) lucide.createIcons();
    },

    _drawNeighborhoodOverlay(data, lat, lng) {
        this.clearNeighborhoodOverlay();
        const vibe = data.vibe || {};
        const walkScore = (data.walkability || {}).score || 0;

        // Walk score aura ring
        const hue = walkScore >= 70 ? 142 : walkScore >= 40 ? 48 : 0;
        this._neighborhoodOverlay = new google.maps.Circle({
            center: { lat, lng },
            radius: 500,
            fillColor: `hsl(${hue}, 70%, 55%)`,
            fillOpacity: 0.08,
            strokeColor: `hsl(${hue}, 70%, 55%)`,
            strokeOpacity: 0.3,
            strokeWeight: 2,
            map: this.map,
            clickable: false,
        });
    },

    clearNeighborhoodIntel() {
        const panel = document.getElementById('neighborhood-panel');
        if (panel) panel.innerHTML = '<p class="hint-text">Toggle on to see neighborhood data for the map center.</p>';
        this.clearNeighborhoodOverlay();
    },

    clearNeighborhoodOverlay() {
        if (this._neighborhoodOverlay) {
            this._neighborhoodOverlay.setMap(null);
            this._neighborhoodOverlay = null;
        }
    },
};
