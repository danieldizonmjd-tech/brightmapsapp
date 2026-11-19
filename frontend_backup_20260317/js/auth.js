/**
 * auth.js — Authentication, billing, session, and user-state mixin
 */

export const AuthMixin = {
    _initAuthUI() {
        document.getElementById('account-btn')?.addEventListener('click', () => {
            this._openAuthModal(this.currentUser ? 'account' : 'signin');
        });

        document.getElementById('auth-close-btn')?.addEventListener('click', () => {
            document.getElementById('auth-modal')?.classList.add('hidden');
        });

        document.getElementById('auth-tab-signin')?.addEventListener('click', () => this._setAuthMode('signin'));
        document.getElementById('auth-tab-register')?.addEventListener('click', () => this._setAuthMode('register'));

        document.getElementById('auth-form')?.addEventListener('submit', (e) => this._submitAuth(e));
        document.getElementById('auth-logout-btn')?.addEventListener('click', () => this._logout());
        document.getElementById('billing-pay-btn')?.addEventListener('click', () => this._submitPayment());
        document.getElementById('auth-guest-btn')?.addEventListener('click', () => this._continueAsGuest());
    },

    _setAuthMode(mode) {
        this.authMode = mode;
        document.getElementById('auth-tab-signin')?.classList.toggle('active', mode === 'signin');
        document.getElementById('auth-tab-register')?.classList.toggle('active', mode === 'register');
        const submit = document.getElementById('auth-submit-btn');
        const subtitle = document.getElementById('auth-subtitle');
        const passwordInput = document.getElementById('auth-password');
        if (submit) submit.textContent = mode === 'signin' ? 'Sign In' : 'Create Account';
        if (subtitle) subtitle.textContent = mode === 'signin'
            ? 'Sign in to sync places, recents, and preferences.'
            : 'Create an account to start your 7-day free trial.';
        if (passwordInput) passwordInput.autocomplete = mode === 'signin' ? 'current-password' : 'new-password';
    },

    _openAuthModal(mode = 'signin') {
        const modal = document.getElementById('auth-modal');
        if (!modal) return;
        modal.classList.remove('hidden');
        if (mode === 'signin' || mode === 'register') this._setAuthMode(mode);
        this._updateAccountUI();
    },

    async _restoreSession() {
        // ── DEV BYPASS ─────────────────────────────────────────────────────────
        const _isLocalhost = ['localhost', '127.0.0.1'].includes(location.hostname);
        const _hasDevParam = new URLSearchParams(location.search).has('dev');
        if (_isLocalhost && (_hasDevParam || localStorage.getItem('wm-dev-bypass') === '1')) {
            this.authToken = 'dev-bypass';
            this.currentUser = { email: 'dev@localhost', id: 'dev', name: 'Dev User' };
            this.billingAccess = { active: true, plan: 'dev' };
            localStorage.setItem('wm-dev-bypass', '1');
            this._updateAccountUI();
            this._showToast('👨‍💻 Dev mode — auth bypassed', 'success');
            return;
        }
        // ───────────────────────────────────────────────────────────────────────

        this.authToken = localStorage.getItem('wm-auth-token');
        if (!this.authToken) {
            this._updateAccountUI();
            this._openAuthModal('signin');
            return;
        }

        try {
            const meResp = await this._apiFetch('/api/auth/me');
            if (!meResp.ok) throw new Error('Session invalid');
            const me = await meResp.json();
            this.currentUser = me.user;
            this.billingAccess = me.access;
            await this._pullUserState();
            this._showToast(`Welcome back, ${this.currentUser.email}`, 'success');
        } catch {
            this.authToken = null;
            this.currentUser = null;
            this.billingAccess = null;
            localStorage.removeItem('wm-auth-token');
            this._openAuthModal('signin');
        }
        this._updateAccountUI();
    },

    async _submitAuth(event) {
        event.preventDefault();
        const email = document.getElementById('auth-email')?.value?.trim() || '';
        const password = document.getElementById('auth-password')?.value || '';
        if (!email || !password) {
            this._showToast('Email and password are required.', 'error');
            return;
        }

        try {
            const endpoint = this.authMode === 'register' ? '/api/auth/register' : '/api/auth/login';
            const resp = await fetch(endpoint, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ email, password }),
            });
            const data = await resp.json().catch(() => ({}));
            if (!resp.ok) throw new Error(data.detail || 'Authentication failed.');

            this.authToken = data.token;
            this.currentUser = data.user;
            this.billingAccess = data.access;
            localStorage.setItem('wm-auth-token', this.authToken);

            await this._pullUserState();
            this._updateAccountUI();
            this._showToast(this.authMode === 'register' ? 'Account created. Trial started.' : 'Signed in.', 'success');
        } catch (err) {
            this._showToast(err.message || 'Authentication failed.', 'error');
        }
    },

    async _logout() {
        try {
            if (this.authToken && this.authToken !== 'dev-bypass')
                await this._apiFetch('/api/auth/logout', { method: 'POST' });
        } catch {
            // best effort logout
        }
        this.authToken = null;
        this.currentUser = null;
        this.billingAccess = null;
        this.isGuest = false;
        localStorage.removeItem('wm-auth-token');
        localStorage.removeItem('wm-dev-bypass');
        this._updateAccountUI();
        this._openAuthModal('signin');
    },

    _continueAsGuest() {
        this.authToken = 'guest-bypass';
        this.currentUser = { email: 'Guest User', id: 'guest', name: 'Guest' };
        this.billingAccess = { has_access: true, is_paid: false, in_trial: true, trial_days_left: 7 };
        this.isGuest = true;

        document.getElementById('auth-modal')?.classList.add('hidden');
        this._updateAccountUI();
        this._showToast('Browsing as guest — data will not be saved.', 'success');
    },

    /** Console shortcut: App.devLogin() — localhost only */
    devLogin() {
        if (!['localhost', '127.0.0.1'].includes(location.hostname)) {
            console.warn('devLogin() is only available on localhost.');
            return;
        }
        localStorage.setItem('wm-dev-bypass', '1');
        location.reload();
    },

    /** Console shortcut: App.devLogout() — clears dev bypass and shows auth modal */
    devLogout() {
        localStorage.removeItem('wm-dev-bypass');
        this.authToken = null;
        this.currentUser = null;
        this.billingAccess = null;
        this._updateAccountUI();
        this._openAuthModal('signin');
        console.info('Dev bypass cleared. Reload to reset fully.');
    },

    async _submitPayment() {
        if (!this.currentUser) {
            this._showToast('Sign in before payment.', 'error');
            return;
        }
        const cardholderName = document.getElementById('billing-name')?.value?.trim() || '';
        const cardLast4 = document.getElementById('billing-last4')?.value?.trim() || '';
        if (cardholderName.length < 2 || !/^\d{4}$/.test(cardLast4)) {
            this._showToast('Enter cardholder name and valid last 4 digits.', 'error');
            return;
        }
        try {
            const resp = await this._apiFetch('/api/billing/pay-once', {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ cardholder_name: cardholderName, card_last4: cardLast4 }),
            });
            const data = await resp.json().catch(() => ({}));
            if (!resp.ok) throw new Error(data.detail || 'Payment failed.');
            this.billingAccess = data.access;
            this._updateAccountUI();
            this._showToast('Payment successful. Access unlocked.', 'success');
        } catch (err) {
            this._showToast(err.message || 'Payment failed.', 'error');
        }
    },

    _updateAccountUI() {
        const chipLabel = document.getElementById('account-chip-label');
        const trialStatus = document.getElementById('trial-status');
        const billingPanel = document.getElementById('billing-panel');
        const logoutBtn = document.getElementById('auth-logout-btn');
        const authForm = document.getElementById('auth-form');

        if (chipLabel) {
            if (!this.currentUser) chipLabel.textContent = 'Sign in';
            else if (this.billingAccess?.is_paid) chipLabel.textContent = 'Premium';
            else chipLabel.textContent = `Trial ${this.billingAccess?.trial_days_left || 0}d`;
        }

        if (trialStatus) {
            if (!this.currentUser) trialStatus.textContent = 'Sign in to start free trial.';
            else if (this.billingAccess?.has_access) {
                trialStatus.textContent = this.billingAccess?.is_paid
                    ? 'Premium unlocked. One-time payment complete.'
                    : `Trial active: ${this.billingAccess?.trial_days_left || 0} days left.`;
            } else {
                trialStatus.textContent = 'Trial ended. One-time $5 unlock required.';
            }
        }

        if (billingPanel) billingPanel.classList.toggle('hidden', !this.currentUser || !!this.billingAccess?.has_access);
        if (logoutBtn) logoutBtn.classList.toggle('hidden', !this.currentUser);
        if (authForm) authForm.classList.toggle('hidden', !!this.currentUser);

        const guestBtn = document.getElementById('auth-guest-btn');
        if (guestBtn) guestBtn.classList.toggle('hidden', !!this.currentUser);
    },

    async _pullUserState() {
        if (!this.authToken) return;
        try {
            const resp = await this._apiFetch('/api/user/state');
            if (!resp.ok) return;
            const data = await resp.json();

            if (data.prefs && typeof data.prefs === 'object') {
                this.savedPlaces = data.prefs.saved_places || this.savedPlaces || {};
                if (window.Controls) {
                    if (data.prefs.mode && (data.prefs.mode === 'pedestrian' || data.prefs.mode === 'cyclist')) {
                        Controls.mode = data.prefs.mode;
                        document.querySelectorAll('.mode-btn').forEach(b => b.classList.toggle('active', b.dataset.mode === Controls.mode));
                    }
                    Controls.includeTransitRouting = !!data.prefs.include_transit_routing;
                    const transitToggle = document.getElementById('toggle-transit-routing-top');
                    if (transitToggle) transitToggle.checked = Controls.includeTransitRouting;
                }
                const preferredTheme = data.prefs.theme;
                if (preferredTheme && (preferredTheme === 'light' || preferredTheme === 'dark')) {
                    document.documentElement.setAttribute('data-theme', preferredTheme);
                    localStorage.setItem('wm-theme', preferredTheme);
                    this._updateThemeIcon(preferredTheme);
                    if (this.map && this.map.getMapTypeId() === 'roadmap') {
                        this.map.setOptions({ styles: preferredTheme === 'dark' ? (this._darkStyle || []) : [] });
                    }
                }
            }
            if (Array.isArray(data.recent_trips)) this.recentTrips = data.recent_trips;
            this._renderRecentTrips();
        } catch {
            // silent pull failure
        }
    },

    async _pushUserState() {
        if (!this.authToken || this.isGuest) return;
        try {
            await this._apiFetch('/api/user/state', {
                method: 'PUT',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({
                    prefs: {
                        saved_places: this.savedPlaces || {},
                        theme: document.documentElement.getAttribute('data-theme') || 'light',
                        mode: Controls?.mode || 'pedestrian',
                        include_transit_routing: !!Controls?.includeTransitRouting,
                    },
                    recent_trips: this.recentTrips || [],
                }),
            });
        } catch {
            // sync is best effort
        }
    },

    _ensureAccessForRouting() {
        if (!this.currentUser) {
            this._openAuthModal('signin');
            this._showToast('Sign in to use route planning.', 'info');
            return false;
        }
        if (!this.billingAccess?.has_access) {
            this._openAuthModal('account');
            this._showToast('Trial ended. Complete $5 unlock to continue routing.', 'error');
            return false;
        }
        return true;
    },
};
