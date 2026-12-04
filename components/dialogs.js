'use client';

import { useEffect, useRef, useState } from 'react';
import { BusyButton } from './ui.js';
import { api, formatBytes, shortFingerprint } from './format.js';

function Modal({ title, onClose, children, footer }) {
  const ref = useRef();
  useEffect(() => { if (!ref.current.open) ref.current.showModal(); }, []);
  return <dialog ref={ref} aria-labelledby="modal-title" onCancel={event => { event.preventDefault(); onClose(); }}>
    <div className="modal"><div className="modal-head"><h2 id="modal-title">{title}</h2><button className="icon-btn" aria-label="Close dialog" onClick={onClose}>×</button></div>
      <div className="modal-body">{children}</div><div className="modal-foot">{footer}</div></div>
  </dialog>;
}

// Files are read in place by this app, so the picker lists this computer's folders instead of uploading through the browser.
export function SendDialog({ app, device, onClose }) {
  const [listing, setListing] = useState(null), [pathInput, setPathInput] = useState(''), [selected, setSelected] = useState([]), [error, setError] = useState('');
  const open = async target => { try { const result = await api(`/api/browse${target ? `?path=${encodeURIComponent(target)}` : ''}`); setListing(result); setPathInput(result.path); setError(''); } catch (failure) { setError(failure.message); } };
  useEffect(() => { void open(''); }, []);
  const toggle = entry => setSelected(list => list.some(item => item.path === entry.path) ? list.filter(item => item.path !== entry.path) : [...list, entry]);
  // Inside the Windows/desktop app (Electron), the system file dialogs are available too.
  const native = typeof window !== 'undefined' ? window.fileer : null;
  const pickNative = async folders => { try { const picked = await native.pick({ folders }); setSelected(list => [...list, ...picked.filter(entry => !list.some(item => item.path === entry.path))]); } catch (failure) { setError(failure.message); } };
  const send = async () => {
    try { await api('/api/send', { method: 'POST', body: { device: device.key, paths: selected.map(item => item.path) } }); onClose(); location.hash = 'transfers'; app.notify('Offer sent. Read the code to the receiver.'); await app.refresh(); }
    catch (failure) { setError(failure.message); }
  };
  const total = selected.reduce((sum, item) => sum + (item.size || 0), 0);
  return <Modal title={`Send to ${device.emoji || ''} ${device.name || device.address}`} onClose={onClose} footer={<><span className="grow">{selected.length ? `${selected.length} selected${total ? ` · ${formatBytes(total)}${selected.some(item => item.dir) ? ' + folders' : ''}` : ''}` : 'Choose files or folders.'}</span><button className="btn" onClick={onClose}>Cancel</button><BusyButton className="btn primary" disabled={!selected.length} onClick={send}>Send ↗</BusyButton></>}>
    <form className="picker-path" onSubmit={event => { event.preventDefault(); void open(pathInput); }}>
      <button type="button" className="btn small" disabled={!listing?.parent} onClick={() => open(listing.parent)} aria-label="Parent folder">↑</button>
      <input aria-label="Folder path" value={pathInput} onChange={event => setPathInput(event.target.value)} />
      <button type="submit" className="btn small">Go</button>
      <button type="button" className="btn small" onClick={() => open(listing?.home)}>Home</button>
    </form>
    {(native || listing?.drives?.length > 0) && <div className="actions" style={{ marginBottom: 10 }}>
      {native && <><button type="button" className="btn small" onClick={() => pickNative(false)}>Choose files…</button><button type="button" className="btn small" onClick={() => pickNative(true)}>Choose folder…</button></>}
      {listing?.drives?.map(drive => <button type="button" key={drive} className="btn small text" onClick={() => open(drive)}>{drive}</button>)}
    </div>}
    <div className="picker" role="list">{!listing ? <div className="loading">LOADING…</div> : !listing.entries.length ? <p className="empty-inline" style={{ padding: 12 }}>This folder is empty.</p> : listing.entries.map(entry => {
      const checked = selected.some(item => item.path === entry.path);
      return <div className="picker-row" role="listitem" key={entry.path}>
        <input type="checkbox" checked={checked} onChange={() => toggle(entry)} aria-label={`Select ${entry.name}`} />
        {entry.dir ? <button type="button" className="name" onClick={() => open(entry.path)}>📁 {entry.name}</button> : <span className="name">{entry.name}</span>}
        <span className="size">{entry.dir ? 'folder' : formatBytes(entry.size)}</span>
      </div>;
    })}</div>
    {selected.length > 0 && <div className="selected-list">{selected.map(item => <span className="chip" key={item.path} title={item.path}><span>{item.dir ? '📁 ' : ''}{item.name}</span><button type="button" aria-label={`Remove ${item.name}`} onClick={() => toggle(item)}>×</button></span>)}</div>}
    <small style={{ marginTop: 12 }}>Folders keep their structure. Files are read in place and must not change while sending. Hidden files are not listed.</small>
    <div className="form-error" role="alert">{error}</div>
  </Modal>;
}

export function IncomingDialog({ app, offer, onClose }) {
  const [code, setCode] = useState(''), [error, setError] = useState('');
  const accept = async () => { try { await api(`/api/offers/${offer.id}/accept`, { method: 'POST', body: { code } }); app.notify('Accepted. Receiving…'); location.hash = 'transfers'; await app.refresh(); } catch (failure) { setError(failure.message); await app.refresh(); } };
  const reject = async () => { await app.run(() => api(`/api/offers/${offer.id}/reject`, { method: 'POST' })); };
  const tight = offer.freeBytes !== null && offer.freeBytes < offer.totalBytes - offer.doneBytes;
  return <Modal title={offer.resume ? 'Resume a share?' : 'Incoming share'} onClose={onClose} footer={<><span className="grow">Nothing is saved until you accept.</span><BusyButton className="btn danger" onClick={reject}>Decline</BusyButton><BusyButton className="btn primary" disabled={code.length !== 4} onClick={accept}>Accept ↓</BusyButton></>}>
    <div className="offer-from"><span className="card-emoji" aria-hidden="true">{offer.peer.emoji}</span><div><h3>{offer.peer.name}</h3><small>{offer.peer.address} · key {shortFingerprint(offer.peer.fingerprint)}… {offer.peer.paired ? '· paired before' : '· new device'}</small></div></div>
    <p>wants to send <strong>{offer.fileCount} file{offer.fileCount === 1 ? '' : 's'}</strong> ({formatBytes(offer.totalBytes)}){offer.resume ? `; ${formatBytes(offer.doneBytes)} already received and kept` : ''}.</p>
    {tight && <div className="warning danger">Not enough free space: {formatBytes(offer.freeBytes)} available.</div>}
    <ul className="file-list">{offer.files.map(file => <li key={file.path}><span>{file.path}</span><span>{formatBytes(file.size)}</span></li>)}{offer.fileCount > offer.files.length && <li><span>…and {offer.fileCount - offer.files.length} more</span><span /></li>}</ul>
    <div className="field" style={{ marginTop: 20 }}>
      <label htmlFor="offer-code">Type the 4-digit code shown on {offer.peer.name}</label>
      <input id="offer-code" className="code-input" inputMode="numeric" autoComplete="off" maxLength={4} autoFocus value={code} onChange={event => { setCode(event.target.value.replace(/\D/g, '').slice(0, 4)); setError(''); }} onKeyDown={event => { if (event.key === 'Enter' && code.length === 4) void accept(); }} />
      <small>The code proves you are connected to that device and nobody is in between. A wrong code stops the share.</small>
    </div>
    <div className="form-error" role="alert">{error}</div>
  </Modal>;
}
