'use client';

import { useCallback, useEffect, useRef, useState } from 'react';
import { APP_NAME, BrandIcon, Splash } from './brand.js';
import { useDisplay } from './display.js';
import { Devices } from './devices.js';
import { Transfers } from './transfers.js';
import { History } from './history.js';
import { Settings } from './settings.js';
import { IncomingDialog, SendDialog, TextDialog } from './dialogs.js';
import { api } from './format.js';

const VIEWS = ['devices', 'transfers', 'history', 'settings'];
const ACTIVE = ['connecting', 'awaiting-receiver', 'sending', 'verifying', 'awaiting-user', 'accepted'];

const icons = {
  devices: <svg className="nav-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" aria-hidden="true"><rect x="3" y="4" width="13" height="10" rx="1.5" /><path d="M7 18h5M9.5 14v4" /><rect x="17" y="8" width="5" height="11" rx="1.2" /></svg>,
  transfers: <svg className="nav-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="M7 20V5M3 9l4-4 4 4M17 4v15m-4-4 4 4 4-4" /></svg>,
  history: <svg className="nav-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="M3.5 12a8.5 8.5 0 1 0 2.5-6M3 4v4h4M12 7.5V12l3 2" /></svg>,
  settings: <svg className="nav-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><circle cx="12" cy="12" r="3" /><path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1Z" /></svg>,
};

function Sidebar({ view, state }) {
  const active = state?.transfers.filter(item => ACTIVE.includes(item.state)).length || 0;
  const link = (id, label) => <a href={`#${id}`} aria-label={label} className={view === id ? 'active' : ''} aria-current={view === id ? 'page' : undefined}>{icons[id]} {label}{id === 'transfers' && active > 0 && <span className="nav-count">{active}</span>}</a>;
  const listening = state?.status.peer === 'listening';
  return <aside className="sidebar"><a href="#devices" className="brand" aria-label={`${APP_NAME} home`}><span className="brand-symbol"><BrandIcon /></span><span className="brand-name">{APP_NAME}</span></a>
    <div className="side-label">SHARE</div>
    <nav aria-label="Main navigation">{link('devices', 'Devices')}{link('transfers', 'Transfers')}{link('history', 'History')}<div className="nav-divider" />{link('settings', 'Settings')}</nav>
    <div className="side-bottom" title={state?.status.error || ''}><span className={`status-dot ${listening ? 'on' : state?.status.peer === 'error' ? 'error' : ''}`} /><span>{listening ? `Receiving · port ${state.status.port}` : state?.status.peer === 'error' ? 'Not receiving' : 'Starting'}</span></div>
  </aside>;
}

export default function Deyli() {
  useDisplay();
  const [state, setState] = useState(null), [error, setError] = useState(''), [view, setView] = useState('devices');
  const [sendTo, setSendTo] = useState(null), [textTo, setTextTo] = useState(null), [toast, setToast] = useState(''), [dismissed, setDismissed] = useState([]);
  const toastTimer = useRef(), version = useRef(-1);
  const notify = useCallback(message => { setToast(message); clearTimeout(toastTimer.current); toastTimer.current = setTimeout(() => setToast(''), 4500); }, []);
  const refresh = useCallback(async () => {
    const next = await api('/api/state');
    if (next.version !== version.current) { version.current = next.version; setState(next); }
    setError('');
  }, []);
  const run = useCallback(async task => { try { const result = await task(); await refresh(); return result; } catch (failure) { notify(failure.message); await refresh().catch(() => {}); return undefined; } }, [notify, refresh]);

  useEffect(() => {
    const route = () => { const next = location.hash.slice(1); setView(VIEWS.includes(next) ? next : 'devices'); };
    route(); window.addEventListener('hashchange', route);
    let stopped = false, timer;
    const loop = async () => { try { await refresh(); } catch (failure) { setError(failure.message); } if (!stopped) timer = setTimeout(loop, document.hidden ? 3000 : 700); };
    loop();
    return () => { stopped = true; clearTimeout(timer); window.removeEventListener('hashchange', route); };
  }, [refresh]);

  const app = { state, run, notify, refresh, openSend: setSendTo, openText: setTextTo };
  const incoming = state?.transfers.find(item => item.direction === 'in' && item.state === 'awaiting-user' && !dismissed.includes(item.id));
  const titles = { devices: 'DEVICES', transfers: 'TRANSFERS', history: 'HISTORY', settings: 'SETTINGS' };
  return <>
    <a className="skip-link" href="#main">Skip to content</a>
    <Sidebar view={view} state={state} />
    <div className="workspace">
      <header className="topbar">
        <div className="me">{state && <><span className="me-emoji" aria-hidden="true">{state.me.emoji}</span><span className="me-text"><span className="me-name">{state.me.name}</span><span className="me-sub">This device · {state.me.addresses[0] || 'no network'}:{state.me.port}</span></span></>}</div>
        <div><strong className="desktop-only">{titles[view]}</strong></div>
      </header>
      <main id="main" tabIndex={-1}>
        {!state ? (error ? <div className="empty-list"><div className="empty-symbol">!</div><h3>Unable to reach the fileER engine.</h3><p>{error}</p><button className="btn primary" onClick={() => location.reload()}>Try again ↻</button></div> : <div className="loading">LOADING…</div>) : <>
          {state.status.peer === 'error' && <div className="warning danger warning-action" role="alert"><span>{state.status.error} Other devices cannot send to this one until it is fixed.{state.status.retryAt > Date.now() ? ` Trying again in ${Math.ceil((state.status.retryAt - Date.now()) / 1000)} s.` : ''}</span><button type="button" className="btn small" onClick={() => app.run(() => api('/api/network/retry', { method: 'POST' }))}>Retry ↻</button></div>}
          {view === 'devices' && <Devices app={app} />}
          {view === 'transfers' && <Transfers app={app} onReview={id => setDismissed(list => list.filter(item => item !== id))} />}
          {view === 'history' && <History app={app} />}
          {view === 'settings' && <Settings app={app} />}
        </>}
      </main>
    </div>
    {sendTo && state && <SendDialog app={app} device={sendTo} onClose={() => setSendTo(null)} />}
    {textTo && state && <TextDialog app={app} device={textTo} onClose={() => setTextTo(null)} />}
    {incoming && !sendTo && !textTo && <IncomingDialog key={incoming.id} app={app} offer={incoming} onClose={() => setDismissed(list => [...list, incoming.id])} />}
    <Splash />
    <div id="toast" role="status" aria-live="polite" className={toast ? 'visible' : ''}>{toast}</div>
  </>;
}
