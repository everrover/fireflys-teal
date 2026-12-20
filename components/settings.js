'use client';

import { useState } from 'react';
import { BusyButton, Heading } from './ui.js';
import { DisplaySettings } from './display.js';
import { api, formatBytes, shortFingerprint } from './format.js';

// Accordion: one section open at a time. Closed sections stay mounted (hidden), so unsaved input is kept.
function Panel({ number, title, small, open, onToggle, children }) {
  const bodyId = `settings-panel-${number}`;
  return <section className={`panel settings-panel ${open ? 'open' : 'collapsed'}`}><div className="panel-head"><button type="button" className="panel-toggle" aria-expanded={open} aria-controls={bodyId} onClick={onToggle}><span className="panel-number">{number}</span><h2>{title}</h2>{small && <small>{small}</small>}<span className="panel-chevron" aria-hidden="true">⌄</span></button></div><div className="panel-body" id={bodyId} role="region" aria-label={title} hidden={!open}>{children}</div></section>;
}

const fromState = state => ({ name: state.me.name, emoji: state.me.emoji, destination: state.settings.destination, staging: state.settings.staging || '', peerPort: String(state.settings.peerPort), discovery: state.settings.discovery, codeTimeout: String(state.settings.codeTimeout) });

export function Settings({ app }) {
  const { state } = app;
  const [openPanel, setOpenPanel] = useState('00'), [draft, setDraft] = useState(() => fromState(state)), [error, setError] = useState(''), [busy, setBusy] = useState(false);
  const section = number => ({ number, open: openPanel === number, onToggle: () => setOpenPanel(current => current === number ? null : number) });
  const field = key => ({ value: draft[key], onChange: event => setDraft(previous => ({ ...previous, [key]: event.target.value })) });
  const saved = fromState(state), dirty = JSON.stringify(saved) !== JSON.stringify(draft);
  async function save(event) {
    event.preventDefault(); if (busy) return; setBusy(true); setError('');
    try {
      if (draft.name !== saved.name || draft.emoji !== saved.emoji) await api('/api/identity', { method: 'PATCH', body: { name: draft.name, emoji: draft.emoji } });
      const patch = {};
      if (draft.destination !== saved.destination) patch.destination = draft.destination;
      if (draft.staging !== saved.staging) patch.staging = draft.staging;
      if (draft.peerPort !== saved.peerPort) patch.peerPort = Number(draft.peerPort);
      if (draft.discovery !== saved.discovery) patch.discovery = draft.discovery;
      if (draft.codeTimeout !== saved.codeTimeout) patch.codeTimeout = Number(draft.codeTimeout);
      if (Object.keys(patch).length) await api('/api/settings', { method: 'PATCH', body: patch });
      await app.refresh(); app.notify('Settings saved.');
    } catch (failure) { setError(failure.message); } finally { setBusy(false); }
  }
  return <><Heading title="Settings" />
    <form className="settings-layout" onSubmit={save}>
      <Panel {...section('00')} title="Display" small="MODE + ACCENT"><DisplaySettings /></Panel>
      <Panel {...section('01')} title="Identity" small="NAME + KEY">
        <div className="form-grid"><div className="field"><label htmlFor="device-name">Device name</label><input id="device-name" maxLength={40} required {...field('name')} /></div>
          <div className="field"><label htmlFor="device-emoji">Emoji</label><input id="device-emoji" className="emoji-input" maxLength={8} required {...field('emoji')} /></div></div>
        <div className="actions"><BusyButton className="btn small" onClick={async () => { await app.run(() => api('/api/identity', { method: 'PATCH', body: { regenerate: true } })); const next = await api('/api/state'); setDraft(previous => ({ ...previous, name: next.me.name, emoji: next.me.emoji })); }}>New random name ↻</BusyButton></div>
        <div className="field" style={{ marginTop: 19 }}><span className="field-label">Certificate fingerprint (SHA-256)</span><div className="token-box"><code>{state.me.fingerprint.replace(/(.{4})(?!$)/g, '$1 ')}</code></div>
          <small>This device’s key never leaves it. Names are labels others see; the key and the code check are what identify a device. Installed apps keep their name until you change it.</small></div>
      </Panel>
      <Panel {...section('02')} title="Paired devices" small={`${state.paired.length} PINNED`}>
        {!state.paired.length ? <p className="empty-inline">No paired devices yet. A device is paired after its first share that passed the code check. Its key is then pinned: if the same device comes back with a different key, it is blocked.</p> :
          <ul className="row-list">{state.paired.map(device => <li key={device.id}><span className="card-emoji" aria-hidden="true">{device.emoji}</span><div className="grow"><strong>{device.name}</strong><small>Key {shortFingerprint(device.fingerprint)}… · paired {new Date(device.pairedAt).toLocaleDateString()}</small></div><BusyButton className="btn danger small" onClick={() => confirm(`Forget ${device.name}? The next share needs a new code check.`) && app.run(() => api(`/api/paired/${device.id}`, { method: 'DELETE' }))}>Forget</BusyButton></li>)}</ul>}
      </Panel>
      <Panel {...section('03')} title="Verification" small="CODE CHECK">
        <div className="field"><span className="field-label">Method</span>
          <label className="check-row"><input type="radio" name="verification" checked readOnly /> Comparison code (default) — the receiver types the 4 digits shown by the sender</label>
          <label className="check-row"><input type="checkbox" checked readOnly /> QR code — always offered too: the sender shows a QR code next to the 4 digits, and the receiver can scan it instead of typing (fileER on iPhone, iPad and Android, or this app on a computer with a camera)</label></div>
        <div className="field"><label htmlFor="code-timeout">Code expires after</label>
          <select id="code-timeout" {...field('codeTimeout')}><option value="0">No timer</option><option value="2">2 minutes</option><option value="5">5 minutes (default)</option><option value="15">15 minutes</option></select>
          <small>Applies to shares you receive: if the code is not entered in time, the share stops and the sender has to send again. With no timer it waits until you accept or decline.</small></div>
        <small>Every share is confirmed on both devices, resumes included; there is no auto-accept. After you type a correct code, further shares from that device (same key) need only your OK for 5 minutes; then the code is asked again. A wrong code stops the share, warns both people and blocks retries from that device for 10 minutes after 3 failures.</small>
      </Panel>
      <Panel {...section('04')} title="Receiving and staging" small={state.settings.staging ? "DESTINATION + STAGING" : "DESTINATION"}>
        <div className="field"><label htmlFor="destination">Save received files in</label><input id="destination" required {...field('destination')} />
          <small>Existing files are never overwritten: a number is added to the name. Files are not opened automatically and are not encrypted at rest.</small></div>
        <div className="field"><label htmlFor="staging">Staging folder for partial files</label><input id="staging" placeholder={`Same as above (${state.settings.destination})`} {...field('staging')} />
          <small>Files being received are written here, in a hidden <code>.deyli-staging</code> folder, and moved into place only after every chunk is verified. Leave empty to use the folder above. A folder on another drive works, but each file is then copied when it finishes, which takes longer and needs free space on both drives. Abandoned partials are deleted after 7 days. Partials already started in the old folder are not moved, so those shares start over.</small>
          {draft.staging && <div className="actions"><button type="button" className="btn small" onClick={() => setDraft(previous => ({ ...previous, staging: '' }))}>Use the default ↺</button></div>}</div>
        <small>Free space here: {formatBytes(state.transfers.find(item => item.freeBytes !== undefined)?.freeBytes ?? null)}</small>
      </Panel>
      <Panel {...section('05')} title="Browser guests" small="OFF">
        <div className="warning" role="note">Browser guests are not available yet. When added, they stay off by default and use a one-time PIN, an expiring session and access only to files you choose. Plain HTTP can be read and changed by others on the network, so use them only on trusted networks.</div>
        <label className="check-row muted"><input type="checkbox" disabled checked={false} readOnly /> Allow browser guests</label>
      </Panel>
      <Panel {...section('06')} title="Network" small={`PORT ${state.settings.peerPort}`}>
        <div className="form-grid"><div className="field"><label htmlFor="peer-port">Receiving port (TLS)</label><input id="peer-port" inputMode="numeric" {...field('peerPort')} /><small>Other devices connect here. Allow it in your firewall if devices cannot reach you.</small></div>
          <div className="field"><span className="field-label">This device</span><div className="token-box"><code>{state.me.addresses.map(item => `${item}:${state.settings.peerPort}`).join('  ') || 'No network connection'}</code></div><small>Status: {state.status.peer === 'listening' ? 'receiving' : state.status.error || state.status.peer} · discovery {state.status.discovery}</small></div></div>
        <label className="check-row"><input type="checkbox" checked={draft.discovery} onChange={event => setDraft(previous => ({ ...previous, discovery: event.target.checked }))} /> Announce and discover devices with mDNS (Bonjour)</label>
        <small style={{ marginTop: 8 }}>Discovery data is untrusted: it only suggests addresses. Protocol v{state.protocol}, {formatBytes(state.chunkSize)} chunks, up to 3 parallel streams.</small>
      </Panel>
      <div className="form-error" role="alert">{error}</div>
      <div className="settings-save"><p>{dirty ? 'You have unsaved changes. Display changes apply immediately.' : 'Display changes apply immediately. Other changes take effect after saving.'}</p><div className="actions"><button type="button" className="btn small" disabled={!dirty} onClick={() => { setDraft(fromState(state)); setError(''); }}>Discard</button><button className="btn primary" type="submit" disabled={busy || !dirty}>Save settings ↗</button></div></div>
    </form></>;
}
