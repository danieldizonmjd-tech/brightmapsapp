/**
 * ui.js — Theme toggle, weather widget, toast, loading mixin
 */

export const UIMixin = {
    _showLoading(show) {
        document.getElementById('loading-overlay').classList.toggle('hidden', !show);
    },

    _showToast(message, type = 'info') {
        const container = document.getElementById('toast-container');
        const toast = document.createElement('div');
        toast.className = `toast ${type}`;
        toast.textContent = message;
        container.appendChild(toast);
        setTimeout(() => {
            toast.style.opacity = '0';
            toast.style.transform = 'translateX(100%)';
            setTimeout(() => toast.remove(), 300);
        }, 4000);
    },

    _initThemeToggle() {
        const btn = document.getElementById('theme-toggle');
        if (!btn) return;
        const saved = localStorage.getItem('wm-theme') || 'light';
        this._updateThemeIcon(saved);
        btn.addEventListener('click', () => {
            const current = document.documentElement.getAttribute('data-theme') || 'light';
            const next = current === 'light' ? 'dark' : 'light';
            document.documentElement.setAttribute('data-theme', next);
            localStorage.setItem('wm-theme', next);
            this._updateThemeIcon(next);
            const metaTheme = document.getElementById('theme-color-meta');
            if (metaTheme) metaTheme.content = next === 'dark' ? '#101009' : '#F5F2ED';
            if (this.map) {
                const currentMapType = this.map.getMapTypeId();
                if (currentMapType === 'roadmap') {
                    this.map.setOptions({ styles: this._currentMapStyle });
                }
            }
        });
    },

    _updateThemeIcon(theme) {
        const btn = document.getElementById('theme-toggle');
        if (!btn) return;
        btn.innerHTML = theme === 'dark'
            ? '<i data-lucide="moon"></i>'
            : '<i data-lucide="sun"></i>';
        this._pushUserState();
        if (window.lucide) lucide.createIcons();
    },

    async _loadWeather() {
        const center = this.map?.getCenter();
        if (!center) return;
        try {
            const resp = await fetch(
                `/api/weather?lat=${center.lat().toFixed(3)}&lng=${center.lng().toFixed(3)}`
            );
            if (!resp.ok) return;
            const w = await resp.json();
            if (!w.temp_f) return;
            const uv = w.uv_index || 0;
            const uvLabel = uv >= 8 ? 'Very High UV' : uv >= 6 ? 'High UV' : uv >= 3 ? 'Moderate UV' : 'Low UV';
            const iconName = w.precip_mm > 0.5
                ? 'cloud-rain'
                : w.cloud_cover > 70 ? 'cloud'
                : w.cloud_cover > 30 ? 'cloud-sun'
                : 'sun';
            const weatherEl = document.getElementById('weather-widget');
            if (weatherEl) {
                weatherEl.innerHTML = `<i data-lucide="${iconName}"></i><span>${Math.round(w.feels_like_f ?? w.temp_f)}°F · ${uvLabel}</span>`;
                if (window.lucide) lucide.createIcons();
            }
            this._weatherLoaded = true;
        } catch (e) {
            // Weather is non-critical — fail silently
        }
    },
};
