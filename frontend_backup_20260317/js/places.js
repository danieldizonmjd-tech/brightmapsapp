/**
 * places.js — Nearby places discovery, markers, and chips mixin
 */

export const PlacesMixin = {
    _initNearbyChips() {
        document.querySelectorAll('.nearby-chip').forEach(chip => {
            chip.addEventListener('click', () => {
                const type = chip.dataset.type;
                const wasActive = chip.classList.contains('active');
                document.querySelectorAll('.nearby-chip').forEach(c => c.classList.remove('active'));
                this._clearNearbyPlaces();
                if (wasActive) return;
                chip.classList.add('active');
                this.loadNearbyPlaces(type);
            });
        });
    },

    async loadNearbyPlaces(type) {
        const center = this.map?.getCenter();
        if (!center) return;
        this._showLoading(true);
        try {
            const resp = await fetch(
                `/api/places/nearby?lat=${center.lat().toFixed(4)}&lng=${center.lng().toFixed(4)}&radius=1500&type=${encodeURIComponent(type)}`
            );
            if (!resp.ok) return;
            const data = await resp.json();
            this._displayNearbyPlaces(data.places, type);
            this._drawPlaceMarkers(data.places, type);
        } catch (e) {
            console.error('Nearby places error:', e);
        } finally {
            this._showLoading(false);
        }
    },

    _displayNearbyPlaces(places, type) {
        const container = document.getElementById('nearby-results');
        if (!container) return;
        container.classList.remove('hidden');
        container.innerHTML = '';
        if (!places?.length) {
            container.innerHTML = '<p class="hint-text" style="padding:8px 4px;opacity:.6;">No places found nearby.</p>';
            return;
        }
        places.slice(0, 10).forEach(place => {
            const stars = place.rating
                ? `⭐ ${place.rating.toFixed(1)} <span style="opacity:.6;">(${(place.user_ratings_total || 0).toLocaleString()})</span>`
                : '';
            const openBadge = place.is_open === true
                ? '<span class="iw-badge iw-open">Open</span>'
                : place.is_open === false
                    ? '<span class="iw-badge iw-closed">Closed</span>'
                    : '';
            const vicinity = place.vicinity ? place.vicinity.split(',')[0] : '';
            const div = document.createElement('div');
            div.className = 'nearby-place-item';
            div.innerHTML = `
                <div class="nearby-place-info">
                    <div class="nearby-place-name">${place.name} ${openBadge}</div>
                    <div class="nearby-place-meta">${stars}${vicinity ? (stars ? ' · ' : '') + vicinity : ''}</div>
                </div>
                <button class="nearby-place-go" aria-label="Route to ${place.name}">
                    <i data-lucide="navigation"></i>
                </button>
            `;
            div.querySelector('.nearby-place-go').addEventListener('click', e => {
                e.stopPropagation();
                this._setEnd(place.lat, place.lng);
                const endInput = document.getElementById('end-input');
                if (endInput) endInput.value = place.name;
                this._updateFindBtn?.();
                this.map.panTo({ lat: place.lat, lng: place.lng });
            });
            div.addEventListener('click', () => {
                this.map.panTo({ lat: place.lat, lng: place.lng });
                this.map.setZoom(17);
                if (place.place_id) {
                    this._showPlaceDetails(place.place_id, new google.maps.LatLng(place.lat, place.lng));
                }
            });
            container.appendChild(div);
        });
        if (window.lucide) lucide.createIcons();
    },

    _drawPlaceMarkers(places, type) {
        this._clearNearbyPlaces(false);
        const typeStyles = {
            restaurant:              { color: '#C2410C', glyph: 'F' },
            cafe:                    { color: '#92400E', glyph: 'C' },
            park:                    { color: '#166534', glyph: 'P' },
            pharmacy:                { color: '#BE123C', glyph: '+' },
            grocery_or_supermarket:  { color: '#047857', glyph: 'G' },
            transit_station:         { color: '#1D4ED8', glyph: 'T' },
            gym:                     { color: '#6D28D9', glyph: 'GY' },
            hospital:                { color: '#B91C1C', glyph: 'H' },
        };
        const style = typeStyles[type] || { color: '#334155', glyph: '•' };
        this.nearbyPlaceMarkers = places
            .filter(p => p.lat && p.lng)
            .map(place => {
                const rating = place.rating ? `<span class="poi-rating">${place.rating.toFixed(1)}</span>` : '';
                const html = `<div class="poi-marker" style="--poi-color:${style.color}">
                    <span class="poi-glyph">${style.glyph}</span>
                    ${rating}
                </div>`;
                const marker = new CustomMarker(
                    { lat: place.lat, lng: place.lng },
                    this.map,
                    html,
                    -18, -42
                );
                marker.onClick = () => {
                    if (place.place_id) {
                        this._showPlaceDetails(place.place_id, new google.maps.LatLng(place.lat, place.lng));
                    }
                };
                return marker;
            });
    },

    _clearNearbyPlaces(clearList = true) {
        if (this.nearbyPlaceMarkers) {
            this.nearbyPlaceMarkers.forEach(m => m.setMap(null));
            this.nearbyPlaceMarkers = null;
        }
        if (clearList) {
            document.getElementById('nearby-results')?.classList.add('hidden');
            document.querySelectorAll('.nearby-chip').forEach(c => c.classList.remove('active'));
        }
    },
};
