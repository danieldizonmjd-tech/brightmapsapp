/**
 * onboarding.js — First-run UX walkthrough mixin
 * Shows step-by-step tooltips highlighting key features on first visit.
 */

const ONBOARDING_KEY = 'wm-onboarding-done';

const STEPS = [
    {
        target: '#start-input',
        title: 'Set your start',
        text: 'Type an address or tap the map to set your starting point.',
        position: 'bottom',
    },
    {
        target: '#end-input',
        title: 'Choose a destination',
        text: 'Enter where you want to go — we\'ll find the shadiest route.',
        position: 'bottom',
    },
    {
        target: '#find-route-btn',
        title: 'Find shade-optimized routes',
        text: 'Tap here to calculate routes ranked by shade, safety, and speed.',
        position: 'bottom',
    },
    {
        target: '#shade-pref-slider',
        title: 'Adjust shade preference',
        text: 'Slide right for maximum shade, left for fastest route.',
        position: 'top',
    },
    {
        target: '#controls-toggle',
        title: 'Map layers',
        text: 'Toggle overlays like shadows, bike lanes, transit, and crime.',
        position: 'left',
    },
];

export const OnboardingMixin = {
    _onboardingStep: 0,
    _onboardingOverlay: null,

    startOnboarding() {
        if (localStorage.getItem(ONBOARDING_KEY)) return;
        this._onboardingStep = 0;
        this._showOnboardingStep();
    },

    _showOnboardingStep() {
        const step = STEPS[this._onboardingStep];
        if (!step) {
            this._finishOnboarding();
            return;
        }

        const target = document.querySelector(step.target);
        if (!target) {
            // Skip missing elements
            this._onboardingStep++;
            this._showOnboardingStep();
            return;
        }

        // Remove previous tooltip
        this._removeOnboardingTooltip();

        // Create overlay backdrop
        if (!this._onboardingOverlay) {
            this._onboardingOverlay = document.createElement('div');
            this._onboardingOverlay.className = 'onboarding-overlay';
            document.body.appendChild(this._onboardingOverlay);
        }

        // Highlight the target
        target.classList.add('onboarding-highlight');

        // Create tooltip
        const tooltip = document.createElement('div');
        tooltip.className = `onboarding-tooltip onboarding-${step.position}`;
        tooltip.innerHTML = `
            <div class="onboarding-title">${step.title}</div>
            <div class="onboarding-text">${step.text}</div>
            <div class="onboarding-actions">
                <button class="onboarding-skip">Skip</button>
                <span class="onboarding-counter">${this._onboardingStep + 1} / ${STEPS.length}</span>
                <button class="onboarding-next">${this._onboardingStep < STEPS.length - 1 ? 'Next' : 'Done'}</button>
            </div>
        `;

        document.body.appendChild(tooltip);

        // Position tooltip relative to target
        const rect = target.getBoundingClientRect();
        const gap = 12;

        switch (step.position) {
            case 'bottom':
                tooltip.style.top = `${rect.bottom + gap}px`;
                tooltip.style.left = `${rect.left + rect.width / 2}px`;
                tooltip.style.transform = 'translateX(-50%)';
                break;
            case 'top':
                tooltip.style.bottom = `${window.innerHeight - rect.top + gap}px`;
                tooltip.style.left = `${rect.left + rect.width / 2}px`;
                tooltip.style.transform = 'translateX(-50%)';
                break;
            case 'left':
                tooltip.style.top = `${rect.top + rect.height / 2}px`;
                tooltip.style.right = `${window.innerWidth - rect.left + gap}px`;
                tooltip.style.transform = 'translateY(-50%)';
                break;
            case 'right':
                tooltip.style.top = `${rect.top + rect.height / 2}px`;
                tooltip.style.left = `${rect.right + gap}px`;
                tooltip.style.transform = 'translateY(-50%)';
                break;
        }

        tooltip.querySelector('.onboarding-next').addEventListener('click', () => {
            this._onboardingStep++;
            this._showOnboardingStep();
        });
        tooltip.querySelector('.onboarding-skip').addEventListener('click', () => {
            this._finishOnboarding();
        });
    },

    _removeOnboardingTooltip() {
        document.querySelector('.onboarding-tooltip')?.remove();
        document.querySelector('.onboarding-highlight')?.classList.remove('onboarding-highlight');
    },

    _finishOnboarding() {
        this._removeOnboardingTooltip();
        if (this._onboardingOverlay) {
            this._onboardingOverlay.remove();
            this._onboardingOverlay = null;
        }
        localStorage.setItem(ONBOARDING_KEY, '1');
    },
};
