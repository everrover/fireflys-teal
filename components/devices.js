'use client';

import { useState } from 'react';
import { BusyButton, Empty, Heading } from './ui.js';
import { DEVICE_KIND, api, shortFingerprint } from './format.js';

function DeviceCard({ device, app }) {
  const blocked = device.keyChanged || device.protocolMismatch;
  return <article className={`card ${device.online ? '' : 'offline'} ${blocked ? 'alert' : ''}`.trim()}>
    <div className="card-head"><span className="card-emoji" aria-hidden="true">{device.emoji || '📡'}</span><div className="card-title"><h3>{device.name || device.address}</h3><p>{device.address}</p></div></div>
    <div className="card-tags">
      <span className={`tag ${device.online ? 'ok' : 'dark'}`}>{device.online ? '● Online' : '○ Offline'}</span>
      <span className="tag dark">{device.source === 'manual' ? 'Manual' : 'Nearby'}</span>
      {DEVICE_KIND[device.platform] && <span className="tag dark" title="Device type">{DEVICE_KIND[device.platform][1]}</span>}
      {device.paired && <span className="tag accent">✓ Paired</span>}
      {device.keyChanged && <span className="tag danger">Key changed · blocked</span>}
      {device.protocolMismatch && <span className="tag danger">Protocol v{device.protocol}</span>}
    </div>
    {device.fingerprint && <small>Key {shortFingerprint(device.fingerprint)}… · names are labels, the code check is what counts.</small>}
    {!device.online && device.error && <small>{device.error}</small>}
    <div className="actions" style={{ marginTop: 14 }}>
      <button className="btn primary small" disabled={!device.online || blocked} onClick={() => app.openSend(device)}>Send files ↗</button>
      <button className="btn small" disabled={!device.online || blocked} onClick={() => app.openText(device)}>Send text ✎</button>
      {device.source === 'manual' && <BusyButton className="btn text" onClick={() => app.run(() => api('/api/devices/remove', { method: 'POST', body: { address: device.manualAddress || device.address } }))}>Remove</BusyButton>}
    </div>
  </article>;
}

export function Devices({ app }) {
  const { state } = app, [address, setAddress] = useState('');
  const online = state.devices.filter(device => device.online).length;
  return <>
    <Heading title="Devices" description={`fileER apps on this network appear here. ${online ? `${online} online.` : 'Nothing found yet.'} Both people confirm every share with a 4-digit code.`} actions={<BusyButton className="btn small" onClick={() => app.run(() => api('/api/devices/refresh', { method: 'POST' }))}>Refresh ↻</BusyButton>} />
    {state.devices.length ? <div className="grid">{state.devices.map(device => <DeviceCard key={device.key} device={device} app={app} />)}</div>
      : <Empty symbol="◎" title="Looking for devices…">Open fileER on another computer or phone on the same Wi-Fi or hotspot. If it does not appear, the network may block discovery: add it by address below.</Empty>}
    <div className="add-device">
      <div className="section-title">Add by address</div>
      <form className="inline-form" onSubmit={async event => { event.preventDefault(); const value = address; await app.run(async () => { await api('/api/devices', { method: 'POST', body: { address: value } }); setAddress(''); app.notify(`Added ${value}.`); }); }}>
        <input aria-label="Device address" placeholder="192.168.1.20:53317" value={address} onChange={event => setAddress(event.target.value)} />
        <button className="btn" type="submit" disabled={!address.trim()}>Add device</button>
      </form>
      <small>The other device shows its address in its top bar. This device: {state.me.addresses.map(item => `${item}:${state.me.port}`).join(', ') || 'no network connection'}.</small>
    </div>
  </>;
}
