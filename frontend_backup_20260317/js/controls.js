/**
 * controls.js — UI control handlers for Insite WalkMaps
 */

const Controls = {
    mode: 'pedestrian',
    shadePreference: 50,
    safetyPreference: 50,
    departureTime: null,
    showBikeInfra: false,
    showScooters: false,
    showCrime: false,
    showShadows: false,
    showTransitStops: false,
    showRailLines: false,
    showBusLines: false,
    showTrails: false,
    showAvoidAreas: false,
    showNeighborhood: false,
    includeTransitRouting: false,
    is3D: false,
    departureAuto: true,
    timeSyncTimer: null,

    init() {
        this._initModeToggle();
        this._initShadeSlider();
        this._initSafetySlider();
        this._initTimeInput();
        this._initLayerToggles();
        this._initSidebarToggle();
        this._initBottomSheet();
        this._initShadowTimeSlider();
        this._initMapControls();
        this._setDefaultTime();
        this._startAutoTimeSync();

        if (window.lucide) lucide.createIcons();
    },

    _initModeToggle() {
        document.querySelectorAll('.mode-btn').forEach(btn => {
            btn.addEventListener('click', () => {
                document.querySelectorAll('.mode-btn').forEach(b => b.classList.remove('active'));
                btn.classList.add('active');
                this.mode = btn.dataset.mode;

                const transitSection = document.getElementById('transit-section');
                const bikeToggleRow = document.getElementById('bike-infra-toggle-row');
                const bikeLegend = document.getElementById('bike-legend');
                const prefsSection = document.getElementById('prefs-section');

                if (this.mode === 'car') {
                    // Driving mode: hide walk/bike-specific controls
                    if (prefsSection) prefsSection.classList.add('hidden');
                    if (bikeToggleRow) bikeToggleRow.style.display = 'none';
                    if (bikeLegend) bikeLegend.classList.add('hidden');
                    if (window.App) App.clearBikeInfra();
                } else {
                    if (prefsSection) prefsSection.classList.remove('hidden');
                    if (this.mode === 'cyclist') {
                        if (bikeToggleRow) bikeToggleRow.style.display = '';
                        if (this.showBikeInfra && window.App) {
                            setTimeout(() => App.loadBikeInfra(), 100);
                        }
                    } else {
                        if (bikeToggleRow) bikeToggleRow.style.display = '';
                        if (bikeLegend) bikeLegend.classList.add('hidden');
                        if (window.App && this.showBikeInfra) App.loadBikeInfra();
                    }
                }

                if (transitSection) {
                    transitSection.classList.toggle('hidden', !this.showTransitStops);
                }

                if (window.App && App.hasRouteEndpoints()) App.queueRouteRefresh();
            });
        });
    },

    _initShadeSlider() {
        const slider = document.getElementById('shade-slider');
        const valueEl = document.getElementById('shade-value');
        slider.addEventListener('input', () => {
            this.shadePreference = parseInt(slider.value);
            valueEl.textContent = this.shadePreference + '%';
            if (window.App && App.hasRouteEndpoints()) App.queueRouteRefresh();
        });
    },

    _initSafetySlider() {
        const slider = document.getElementById('safety-slider');
        const valueEl = document.getElementById('safety-value');
        slider.addEventListener('input', () => {
            this.safetyPreference = parseInt(slider.value);
            valueEl.textContent = this.safetyPreference + '%';
            if (window.App && App.hasRouteEndpoints()) App.queueRouteRefresh();
        });
    },

    _initTimeInput() {
        const input = document.getElementById('time-input');
        input.addEventListener('change', () => {
            this.departureTime = input.value;
            this.departureAuto = false;
            if (window.App && App.hasRouteEndpoints()) App.queueRouteRefresh();
        });
    },

    _setDefaultTime() {
        const now = new Date();
        const pad = (n) => String(n).padStart(2, '0');
        const val = `${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(now.getDate())}T${pad(now.getHours())}:${pad(now.getMinutes())}`;
        document.getElementById('time-input').value = val;
        this.departureTime = val;
        this.departureAuto = true;

        const shadowSlider = document.getElementById('shadow-time-slider');
        const shadowValue = document.getElementById('shadow-time-value');
        if (shadowSlider && shadowValue) {
            const sliderHour = now.getHours() + (now.getMinutes() / 60);
            shadowSlider.value = sliderHour.toFixed(2);
            shadowValue.textContent = this._formatHour(sliderHour);
        }
    },

    _startAutoTimeSync() {
        if (this.timeSyncTimer) clearInterval(this.timeSyncTimer);
        this.timeSyncTimer = setInterval(() => {
            if (!this.departureAuto) return;
            const prev = this.departureTime;
            this._setDefaultTime();
            if (window.App && this.showShadows) {
                const slider = document.getElementById('shadow-time-slider');
                if (slider) App.updateShadowPreview(parseFloat(slider.value));
            }
            if (window.App && prev !== this.departureTime && App.hasRouteEndpoints()) {
                App.queueRouteRefresh();
            }
        }, 60000);
    },

    _initLayerToggles() {
        // Crime heatmap toggle
        const crimeToggle = document.getElementById('toggle-crime');
        if (crimeToggle) {
            crimeToggle.addEventListener('change', () => {
                this.showCrime = crimeToggle.checked;
                if (window.App) {
                    if (this.showCrime) App.loadCrimeHeatmap();
                    else App.clearCrimeHeatmap();
                }
            });
        }

        // Shadow overlay toggle
        const shadowToggle = document.getElementById('toggle-shadows');
        if (shadowToggle) {
            shadowToggle.addEventListener('change', () => {
                this.showShadows = shadowToggle.checked;
                const shadowTimeSection = document.getElementById('shadow-time-section');
                if (this.showShadows) {
                    if (shadowTimeSection) shadowTimeSection.classList.remove('hidden');
                    if (window.App && App.currentRoutes) App._loadShadowOverlay();
                    else if (window.App) {
                        // Load shadows for current view even without routes
                        App.updateShadowPreview(parseFloat(document.getElementById('shadow-time-slider').value));
                    }
                } else {
                    if (shadowTimeSection) shadowTimeSection.classList.add('hidden');
                    if (window.App && App.shadowLayer) {
                        App.shadowLayer.setMap(null);
                        App.shadowLayer = null;
                    }
                }
            });
        }

        // Bike infra toggle
        const bikeToggle = document.getElementById('show-bike-infra');
        if (bikeToggle) {
            bikeToggle.addEventListener('change', () => {
                this.showBikeInfra = bikeToggle.checked;
                const bikeLegend = document.getElementById('bike-legend');
                if (window.App) {
                    if (this.showBikeInfra) {
                        App.loadBikeInfra();
                        if (bikeLegend && this.mode === 'cyclist') bikeLegend.classList.remove('hidden');
                    } else {
                        App.clearBikeInfra();
                        if (bikeLegend) bikeLegend.classList.add('hidden');
                    }
                }
            });
        }

        // Transit stops toggle
            const transitToggle = document.getElementById('toggle-transit-stops');
            const scootersToggle = document.getElementById('toggle-scooters');
            const transitRoutingToggle = document.getElementById('toggle-transit-routing-top') || document.getElementById('toggle-transit-routing');
            const transitRoutingToggleLegacy = document.getElementById('toggle-transit-routing');
            const railLinesToggle = document.getElementById('toggle-rail-lines');
            const busLinesToggle = document.getElementById('toggle-bus-lines');
            const trailsToggle = document.getElementById('toggle-trails');
            const avoidAreasToggle = document.getElementById('toggle-avoid-areas');
        if (transitToggle) {
            transitToggle.addEventListener('change', () => {
                this.showTransitStops = transitToggle.checked;
                const transitSection = document.getElementById('transit-section');
                if (transitSection) transitSection.classList.toggle('hidden', !this.showTransitStops);
                if (window.App) {
                    if (this.showTransitStops) App.loadTransitNearby();
                    else App.clearTransitMarkers();
                }
            });
        }
        
        if (scootersToggle) {
            scootersToggle.addEventListener('change', () => {
                this.showScooters = scootersToggle.checked;
                if (window.App) {
                    if (this.showScooters) App.loadScootersNearby();
                    else App.clearScooterMarkers();
                }
            });
        }

        if (transitRoutingToggle) {
            transitRoutingToggle.addEventListener('change', () => {
                this.includeTransitRouting = transitRoutingToggle.checked;
                    if (transitRoutingToggleLegacy && transitRoutingToggleLegacy !== transitRoutingToggle) {
                        transitRoutingToggleLegacy.checked = this.includeTransitRouting;
                    }
                if (window.App && App.hasRouteEndpoints()) App.queueRouteRefresh();
            });
        }

        if (railLinesToggle) {
            railLinesToggle.addEventListener('change', () => {
                this.showRailLines = railLinesToggle.checked;
                if (window.App) App.setTransitNetworkVisible(this.showRailLines || this.showBusLines);
            });
        }

        if (busLinesToggle) {
            busLinesToggle.addEventListener('change', () => {
                this.showBusLines = busLinesToggle.checked;
                if (window.App) App.setTransitNetworkVisible(this.showRailLines || this.showBusLines);
            });
        }

        if (trailsToggle) {
            trailsToggle.addEventListener('change', () => {
                this.showTrails = trailsToggle.checked;
                if (window.App) App.setTrailsVisible(this.showTrails);
            });
        }

        if (avoidAreasToggle) {
            avoidAreasToggle.addEventListener('change', () => {
                this.showAvoidAreas = avoidAreasToggle.checked;
                if (!window.App) return;
                if (this.showAvoidAreas) App.loadAvoidAreas();
                else App.clearAvoidAreas();
            });
        }

        const neighborhoodToggle = document.getElementById('toggle-neighborhood');
        if (neighborhoodToggle) {
            neighborhoodToggle.addEventListener('change', () => {
                this.showNeighborhood = neighborhoodToggle.checked;
                const section = document.getElementById('neighborhood-section');
                if (section) section.classList.toggle('hidden', !this.showNeighborhood);
                if (!window.App) return;
                if (this.showNeighborhood && typeof App.loadNeighborhoodIntel === 'function') App.loadNeighborhoodIntel();
                else if (typeof App.clearNeighborhoodIntel === 'function') App.clearNeighborhoodIntel();
            });
        }
    },

    _initSidebarToggle() {
        const sidebar = document.getElementById('sidebar');
        const toggleBtn = document.getElementById('sidebar-toggle');
        const map = document.getElementById('map');

        if (!sidebar || !toggleBtn || !map) return;

        const updateToggleState = () => {
            toggleBtn.innerHTML = sidebar.classList.contains('collapsed')
                ? '<i data-lucide="panel-left-open"></i>'
                : '<i data-lucide="panel-left-close"></i>';
            toggleBtn.setAttribute('aria-label', sidebar.classList.contains('collapsed') ? 'Show route controls' : 'Hide route controls');
            if (window.lucide) lucide.createIcons();
        };

        updateToggleState();

        toggleBtn.addEventListener('click', () => {
            sidebar.classList.toggle('collapsed');
            document.body.classList.toggle('sidebar-collapsed');
            updateToggleState();
            window.App?.updateMapTrayVisibility?.();
            setTimeout(() => {
                if (window.App && App.map && google.maps) google.maps.event.trigger(App.map, 'resize');
            }, 300);
        });

        map.addEventListener('click', () => {
            if (window.innerWidth <= 768) {
                sidebar.classList.remove('open');
                sidebar.classList.remove('half-open');
                window.App?.updateMapTrayVisibility?.();
            }
        });
    },

    _initBottomSheet() {
        const sidebar = document.getElementById('sidebar');
        const handle = document.getElementById('drag-handle');
        if (!handle) return;

        let startY = 0, currentY = 0, isDragging = false;

        handle.addEventListener('touchstart', (e) => {
            startY = e.touches[0].clientY;
            isDragging = true;
            sidebar.style.transition = 'none';
        }, { passive: true });

        document.addEventListener('touchmove', (e) => {
            if (!isDragging || window.innerWidth > 768) return;
            currentY = e.touches[0].clientY;
            const deltaY = currentY - startY;

            let baseTransform = 0;
            if (sidebar.classList.contains('open')) baseTransform = 0;
            else if (sidebar.classList.contains('half-open')) baseTransform = window.innerHeight * 0.4;
            else baseTransform = window.innerHeight - 84;

            sidebar.style.transform = `translateY(${Math.max(0, baseTransform + deltaY)}px)`;
        }, { passive: true });

        document.addEventListener('touchend', () => {
            if (!isDragging || window.innerWidth > 768) return;
            isDragging = false;
            sidebar.style.transition = '';
            sidebar.style.transform = '';

            const deltaY = currentY - startY;
            if (Math.abs(deltaY) > 50) {
                if (deltaY > 0) {
                    if (sidebar.classList.contains('open')) {
                        sidebar.classList.remove('open');
                        sidebar.classList.add('half-open');
                    } else if (sidebar.classList.contains('half-open')) {
                        sidebar.classList.remove('half-open');
                    }
                } else {
                    if (!sidebar.classList.contains('half-open') && !sidebar.classList.contains('open')) {
                        sidebar.classList.add('half-open');
                    } else if (sidebar.classList.contains('half-open')) {
                        sidebar.classList.remove('half-open');
                        sidebar.classList.add('open');
                    }
                }
            }

            window.App?.updateMapTrayVisibility?.();
        });

        handle.addEventListener('click', () => {
            if (window.innerWidth <= 768) {
                if (sidebar.classList.contains('open')) sidebar.classList.remove('open');
                else if (sidebar.classList.contains('half-open')) {
                    sidebar.classList.remove('half-open');
                    sidebar.classList.add('open');
                } else sidebar.classList.add('half-open');

                window.App?.updateMapTrayVisibility?.();
            }
        });
    },

    _initShadowTimeSlider() {
        const slider = document.getElementById('shadow-time-slider');
        const valueEl = document.getElementById('shadow-time-value');

        slider.addEventListener('input', () => {
            valueEl.textContent = this._formatHour(parseFloat(slider.value));
        });

        slider.addEventListener('change', () => {
            if (window.App) App.updateShadowPreview(parseFloat(slider.value));
        });
    },

    _initMapControls() {
        const roadBtn = document.getElementById('map-type-road');
        const satBtn = document.getElementById('map-type-satellite');
        const toggle3dBtn = document.getElementById('toggle-3d');

        roadBtn.addEventListener('click', () => {
            roadBtn.classList.add('active');
            satBtn.classList.remove('active');
            if (window.App) App.setMapType('roadmap');
        });

        satBtn.addEventListener('click', () => {
            satBtn.classList.add('active');
            roadBtn.classList.remove('active');
            if (window.App) App.setMapType('satellite');
        });

        toggle3dBtn.addEventListener('click', () => {
            this.is3D = !this.is3D;
            toggle3dBtn.classList.toggle('active', this.is3D);
            if (window.App) App.toggle3D(this.is3D);
        });
    },

    _formatHour(hour) {
        const h = Math.floor(hour);
        const m = Math.round((hour - h) * 60);
        const ampm = h >= 12 ? 'PM' : 'AM';
        const h12 = h > 12 ? h - 12 : (h === 0 ? 12 : h);
        return `${h12}:${String(m).padStart(2, '0')} ${ampm}`;
    },

    getDepartureISO() {
        if (this.departureTime) {
            const d = new Date(this.departureTime);
            return d.toISOString();
        }
        return new Date().toISOString();
    },

    getEffectiveMode() {
        return this.mode;
    }
};
