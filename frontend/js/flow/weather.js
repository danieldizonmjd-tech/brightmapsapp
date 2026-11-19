import { el, state } from "./state.js";
import { apiUrl } from "./api.js";
import { escapeHtml } from "./lib.js";

const _s = (d) => `<svg class="wm-wxi" viewBox="0 0 24 24" width="20" height="20">${d}</svg>`;
const _sun = _s('<circle cx="12" cy="12" r="5" fill="#f59e0b"/><g stroke="#f59e0b" stroke-width="2" stroke-linecap="round"><line x1="12" y1="1" x2="12" y2="3"/><line x1="12" y1="21" x2="12" y2="23"/><line x1="1" y1="12" x2="3" y2="12"/><line x1="21" y1="12" x2="23" y2="12"/><line x1="4.2" y1="4.2" x2="5.6" y2="5.6"/><line x1="18.4" y1="18.4" x2="19.8" y2="19.8"/><line x1="4.2" y1="19.8" x2="5.6" y2="18.4"/><line x1="18.4" y1="5.6" x2="19.8" y2="4.2"/></g>');
const _cloud = _s('<path d="M6 19a4 4 0 0 1-.8-7.9A5.5 5.5 0 0 1 16 7.3 4.5 4.5 0 0 1 19.5 15H20a3 3 0 0 1 0 6H6z" fill="none" stroke="#94a3b8" stroke-width="2"/>');
const _rain = _s('<path d="M6 17a4 4 0 0 1-.8-7.9A5.5 5.5 0 0 1 16 5.3 4.5 4.5 0 0 1 19.5 13H20a3 3 0 0 1 0 6H6z" fill="none" stroke="#94a3b8" stroke-width="1.5"/><line x1="8" y1="21" x2="8" y2="23" stroke="#60a5fa" stroke-width="2" stroke-linecap="round"/><line x1="12" y1="21" x2="12" y2="23" stroke="#60a5fa" stroke-width="2" stroke-linecap="round"/><line x1="16" y1="21" x2="16" y2="23" stroke="#60a5fa" stroke-width="2" stroke-linecap="round"/>');
const _snow = _s('<path d="M6 17a4 4 0 0 1-.8-7.9A5.5 5.5 0 0 1 16 5.3 4.5 4.5 0 0 1 19.5 13H20a3 3 0 0 1 0 6H6z" fill="none" stroke="#94a3b8" stroke-width="1.5"/><circle cx="8" cy="22" r="1.5" fill="#e2e8f0"/><circle cx="12" cy="22" r="1.5" fill="#e2e8f0"/><circle cx="16" cy="22" r="1.5" fill="#e2e8f0"/>');
const _storm = _s('<path d="M6 17a4 4 0 0 1-.8-7.9A5.5 5.5 0 0 1 16 5.3 4.5 4.5 0 0 1 19.5 13H20a3 3 0 0 1 0 6H6z" fill="none" stroke="#94a3b8" stroke-width="1.5"/><polyline points="13 16 11 20 15 20 13 24" fill="none" stroke="#f59e0b" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>');
const _fog = _s('<line x1="3" y1="10" x2="21" y2="10" stroke="#94a3b8" stroke-width="2" stroke-linecap="round"/><line x1="5" y1="14" x2="19" y2="14" stroke="#94a3b8" stroke-width="2" stroke-linecap="round"/><line x1="7" y1="18" x2="17" y2="18" stroke="#94a3b8" stroke-width="2" stroke-linecap="round"/>');
const _partcloud = _s('<circle cx="10" cy="8" r="4" fill="#f59e0b"/><path d="M8 19a3.5 3.5 0 0 1-.7-6.9A4.8 4.8 0 0 1 16 8.3 3.9 3.9 0 0 1 19.5 14H20a2.5 2.5 0 0 1 0 5H8z" fill="none" stroke="#94a3b8" stroke-width="1.5"/>');

const _WMO_ICONS = {
  0: _sun, 1: _partcloud, 2: _partcloud, 3: _cloud,
  45: _fog, 48: _fog,
  51: _rain, 53: _rain, 55: _rain,
  61: _rain, 63: _rain, 65: _rain,
  71: _snow, 73: _snow, 75: _snow,
  77: _snow, 80: _rain, 81: _rain, 82: _storm,
  85: _snow, 86: _snow,
  95: _storm, 96: _storm, 99: _storm,
};

const _WMO_LABELS = {
  0: "Clear sky", 1: "Mostly clear", 2: "Partly cloudy", 3: "Overcast",
  45: "Foggy", 48: "Rime fog",
  51: "Light drizzle", 53: "Drizzle", 55: "Heavy drizzle",
  61: "Light rain", 63: "Rain", 65: "Heavy rain",
  71: "Light snow", 73: "Snow", 75: "Heavy snow",
  77: "Snow grains", 80: "Light showers", 81: "Showers", 82: "Heavy showers",
  85: "Light snow showers", 86: "Heavy snow showers",
  95: "Thunderstorm", 96: "Thunderstorm w/ hail", 99: "Severe thunderstorm",
};

function wmoIcon(code) { return _WMO_ICONS[code] ?? _cloud; }
function wmoLabel(code) { return _WMO_LABELS[code] ?? "Unknown"; }

function forecastRainChance(w) {
  return Math.round(
    w.precip_prob ??
    w.hourly?.[0]?.precip_pct ??
    w.daily?.[0]?.precip_pct ??
    0,
  );
}

function comfortSummary(w) {
  const temp = Number(w.feels_like_f ?? w.temp_f ?? 0);
  const uv = Number(w.uv_index ?? 0);
  const wind = Number(w.wind_mph ?? 0);
  const rain = forecastRainChance(w);
  if (rain >= 55) return "Wet commute likely. Bring a shell or shift to transit.";
  if (temp >= 88) return "Hot pavement ahead. Water and shade breaks will help.";
  if (temp <= 42) return "Cold start. Layer up for the first mile.";
  if (wind >= 18) return "Windy conditions. Expect slower cycling and exposed blocks.";
  if (uv >= 7) return "Strong sun today. Shade-first routes are worth it.";
  return "Excellent walking weather right now.";
}

function weatherTone(w) {
  const rain = forecastRainChance(w);
  const temp = Number(w.feels_like_f ?? w.temp_f ?? 0);
  if (rain >= 55) return "Carry rain protection";
  if (temp >= 88) return "Hydrate early";
  if (temp <= 42) return "Layer up";
  return "Comfortable outside";
}

function weatherStamp(dateLike) {
  const d = dateLike ? new Date(dateLike) : new Date();
  return d.toLocaleString([], {
    weekday: "short",
    hour: "numeric",
    minute: "2-digit",
  });
}

function hourLabel(v) {
  const t = v ? new Date(v) : null;
  const hr = t ? t.getHours() : 0;
  const ampm = hr >= 12 ? "PM" : "AM";
  const h12 = hr === 0 ? 12 : hr > 12 ? hr - 12 : hr;
  return `${h12}${ampm}`;
}

function buildHourlyMarkup(w) {
  if (!w.hourly?.length) return '<div class="wm-weather-empty">Hourly forecast unavailable.</div>';
  return `<div class="wm-wx-hscroll">${w.hourly.slice(0, 12).map((h) => `
    <div class="wm-wx-hour">
      <span class="wm-wx-htime">${hourLabel(h.time)}</span>
      <span class="wm-wx-hicon">${wmoIcon(h.weather_code)}</span>
      <span class="wm-wx-htemp">${Math.round(h.temp_f ?? 0)}°</span>
      ${h.precip_pct > 15 ? `<span class="wm-wx-hrain">${Math.round(h.precip_pct)}%</span>` : '<span class="wm-wx-hrain"> </span>'}
    </div>`).join("")}</div>`;
}

function buildDailyMarkup(w) {
  if (!w.daily?.length) return '<div class="wm-weather-empty">Daily forecast unavailable.</div>';
  const days = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
  return w.daily.slice(0, 5).map((d, i) => {
    const dt = d.date ? new Date(`${d.date}T12:00:00`) : null;
    const dayName = i === 0 ? "Today" : dt ? days[dt.getDay()] : "--";
    return `
      <div class="wm-wx-day">
        <span class="wm-wx-dname">${dayName}</span>
        <span class="wm-wx-dicon">${wmoIcon(d.weather_code)}</span>
        <span class="wm-wx-dhi">${Math.round(d.high_f ?? 0)}°</span>
        <span class="wm-wx-dlo">${Math.round(d.low_f ?? 0)}°</span>
        <span class="wm-wx-drain">${d.precip_pct > 15 ? `${Math.round(d.precip_pct)}%` : ""}</span>
      </div>`;
  }).join("");
}

function buildWeatherPanelMarkup(w) {
  const code = w.weather_code ?? 0;
  const icon = wmoIcon(code);
  const label = wmoLabel(code);
  const temp = Math.round(w.feels_like_f ?? w.temp_f ?? 0);
  const actual = Math.round(w.temp_f ?? temp);
  const uv = Math.round(w.uv_index ?? 0);
  const rain = forecastRainChance(w);
  const wind = Math.round(w.wind_mph ?? 0);

  return `
    <div class="wm-weather-sheet">
      <div class="wm-weather-top">
        <div>
          <div class="wm-weather-kicker">Live weather</div>
          <div class="wm-weather-title">Commute concierge</div>
          <div class="wm-weather-sub">${escapeHtml(weatherStamp(w.current_time || w.hourly?.[0]?.time))}</div>
        </div>
        <button class="wm-weather-close" type="button" aria-label="Close weather">
          <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round"><line x1="18" y1="6" x2="6" y2="18"/><line x1="6" y1="6" x2="18" y2="18"/></svg>
        </button>
      </div>

      <div class="wm-wx-hero">
        <span class="wm-wx-icon-lg">${icon}</span>
        <div class="wm-wx-temp-group">
          <span class="wm-wx-temp">${temp}°</span>
          <span class="wm-wx-label">${escapeHtml(label)} • actual ${actual}°</span>
        </div>
      </div>

      <div class="wm-weather-insight">
        <div class="wm-weather-insight-kicker">${escapeHtml(weatherTone(w))}</div>
        <div class="wm-weather-insight-copy">${escapeHtml(comfortSummary(w))}</div>
      </div>

      <div class="wm-wx-details">
        <div class="wm-wx-detail"><span class="wm-wx-dt">Feels</span>${temp}°</div>
        <div class="wm-wx-detail"><span class="wm-wx-dt">Wind</span>${wind} mph</div>
        <div class="wm-wx-detail"><span class="wm-wx-dt">Rain</span>${rain}%</div>
        <div class="wm-wx-detail"><span class="wm-wx-dt">UV</span>${uv}</div>
      </div>

      <section class="wm-weather-section">
        <div class="wm-weather-section-head">
          <span>Next 12 hours</span>
          <span class="wm-weather-pill">${escapeHtml(weatherTone(w))}</span>
        </div>
        ${buildHourlyMarkup(w)}
      </section>

      <section class="wm-weather-section">
        <div class="wm-weather-section-head">
          <span>5-day outlook</span>
          <span class="wm-weather-pill">${Math.round(w.humidity ?? 0)}% humidity</span>
        </div>
        <div class="wm-weather-daily-list">${buildDailyMarkup(w)}</div>
      </section>
    </div>`;
}

function renderOrb(w) {
  if (!el.weatherText) return;
  const code = w.weather_code ?? 0;
  const icon = wmoIcon(code);
  const label = wmoLabel(code);
  const temp = Math.round(w.feels_like_f ?? w.temp_f ?? 0);
  const rain = forecastRainChance(w);
  el.weatherText.innerHTML = `
    ${icon}
    <span class="wm-orb-copy">
      <span class="wm-orb-temp">${temp}°</span>
      <span class="wm-orb-label">${escapeHtml(label)}${rain > 15 ? ` • ${rain}% rain` : ""}</span>
    </span>`;
}

export async function loadWeather() {
  const center = state.map?.getCenter?.();
  if (!center) return;
  const lat = typeof center.lat === "function" ? center.lat() : center.lat;
  const lng = typeof center.lng === "function" ? center.lng() : center.lng;
  try {
    const res = await fetch(apiUrl(`/api/weather?lat=${lat.toFixed(3)}&lng=${lng.toFixed(3)}`));
    if (!res.ok) return;
    const w = await res.json();
    if (!w?.temp_f) return;
    state.weatherData = w;
    renderOrb(w);

    if (!document.getElementById("wm-weather-panel")?.hidden) {
      renderWeatherPanel();
    }

    if (state.weatherTimer) clearInterval(state.weatherTimer);
    state.weatherTimer = setInterval(loadWeather, 15 * 60 * 1000);
  } catch {
    // non-critical
  }
}

export function renderWeatherPanel() {
  const panel = document.getElementById("wm-weather-panel");
  const w = state.weatherData;
  if (!panel || !w) return;

  panel.innerHTML = buildWeatherPanelMarkup(w);
  panel.hidden = false;
  requestAnimationFrame(() => panel.classList.add("is-open"));
  panel.querySelector(".wm-weather-close")?.addEventListener("click", closeWeatherPanel);
}

export function closeWeatherPanel() {
  const panel = document.getElementById("wm-weather-panel");
  if (!panel) return;
  panel.classList.remove("is-open");
  setTimeout(() => { panel.hidden = true; }, 300);
}
