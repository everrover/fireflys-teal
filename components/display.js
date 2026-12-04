'use client';

import { useEffect, useState } from 'react';
import { ACCENTS, normalizeAccent } from '../lib/accents.js';

// Display preferences are per device: `deyli-theme` (dark | light) and `deyli-accent` (see lib/accents.js) in localStorage.
// public/theme-init.js applies both before first paint; this module applies changes and syncs open tabs.
const read = (key, fallback) => { try { return localStorage.getItem(key) || fallback; } catch { return fallback; } };
const write = (key, value) => { try { localStorage.setItem(key, value); } catch { /* Storage may be disabled. */ } };

export function applyDisplay({ theme, accent }) {
  const root = document.documentElement;
  if (theme) {
    root.dataset.theme = theme === 'light' ? 'light' : 'dark';
    document.querySelector('meta[name="theme-color"]')?.setAttribute('content', root.dataset.theme === 'dark' ? '#101317' : '#f3f3ed');
  }
  if (accent) {
    const value = normalizeAccent(accent);
    if (value === 'auto') delete root.dataset.accent; else root.dataset.accent = value;
  }
}

/** Current display preferences, kept in sync with other tabs (and with ZIP imports that restore a theme). */
export function useDisplay() {
  const [display, setDisplay] = useState({ theme: 'dark', accent: 'auto' });
  useEffect(() => {
    setDisplay({ theme: document.documentElement.dataset.theme === 'light' ? 'light' : 'dark', accent: normalizeAccent(read('deyli-accent', 'auto')) });
    const sync = event => {
      if (event.key === 'deyli-theme') { const theme = event.newValue === 'light' ? 'light' : 'dark'; applyDisplay({ theme }); setDisplay(previous => ({ ...previous, theme })); }
      if (event.key === 'deyli-accent') { const accent = normalizeAccent(event.newValue); applyDisplay({ accent }); setDisplay(previous => ({ ...previous, accent })); }
    };
    window.addEventListener('storage', sync);
    return () => window.removeEventListener('storage', sync);
  }, []);
  const update = patch => {
    if (patch.theme) write('deyli-theme', patch.theme);
    if (patch.accent) write('deyli-accent', normalizeAccent(patch.accent));
    applyDisplay(patch);
    setDisplay(previous => ({ ...previous, ...patch }));
  };
  return [display, update];
}

/** Body of Settings › 00 Display: mode switch and accent swatches. Changes apply immediately and do not need Save. */
export function DisplaySettings() {
  const [{ theme, accent }, update] = useDisplay();
  return <>
    <div className="field"><span className="field-label" id="display-mode-label">Mode</span>
      <div className="segmented" role="radiogroup" aria-labelledby="display-mode-label">{[['dark', '☾ Dark'], ['light', '☀ Light']].map(([value, label]) =>
        <button key={value} type="button" role="radio" aria-checked={theme === value} className={theme === value ? 'active' : ''} onClick={() => update({ theme: value })}>{label}</button>)}</div>
    </div>
    <div className="field"><span className="field-label" id="display-accent-label">Accent colour</span>
      <div className="swatches" role="radiogroup" aria-labelledby="display-accent-label">{ACCENTS.map(item => {
        // Swatch colours come from CSS classes (the production CSP blocks inline styles).
        return <button key={item.id} type="button" role="radio" aria-checked={accent === item.id} aria-label={item.id === 'auto' ? 'Auto · orange in dark mode, blue in light mode' : item.label} data-swatch={item.id} className={`swatch ${accent === item.id ? 'active' : ''}`.trim()} onClick={() => update({ accent: item.id })}>
          <span className="swatch-chip" aria-hidden="true" /><span className="swatch-name">{item.label}</span>
        </button>;
      })}</div>
      <small>Applies to headings, buttons, the logo tile and highlights. Auto keeps neon orange in dark mode and blue in light mode. In light mode, White shows as charcoal so text stays readable. Saved on this device only; changes apply immediately.</small>
    </div>
  </>;
}
