'use client';

import { BusyButton, Empty, Heading } from './ui.js';
import { STATE_LABEL, api, formatBytes, formatDuration, stateTone } from './format.js';
import { QrCode, copyText } from './dialogs.js';

const LIVE = ['connecting', 'awaiting-receiver', 'sending', 'verifying', 'awaiting-user', 'accepted'];

function Transfer({ item, app, onReview }) {
  const outgoing = item.direction === 'out', live = LIVE.includes(item.state), isText = item.kind === 'text';
  const percent = item.totalBytes ? Math.floor((item.doneBytes / item.totalBytes) * 1000) / 10 : item.state === 'completed' ? 100 : 0;
  const eta = item.speed ? (item.totalBytes - item.doneBytes) / item.speed : 0;
  return <article className={`card transfer ${['failed'].includes(item.state) ? 'alert' : ''}`}>
    <div className="card-head"><span className="card-emoji" aria-hidden="true">{item.peer.emoji}</span>
      <div className="card-title"><h3>{outgoing ? 'To' : 'From'} {item.peer.name}</h3><p>{isText ? `Message · ${(item.text?.length ?? item.textLength ?? 0).toLocaleString()} characters` : `${item.fileCount} file${item.fileCount === 1 ? '' : 's'} · ${formatBytes(item.totalBytes)}`}</p></div>
      <div className="actions"><span className="tag dark">{outgoing ? '↑ Sending' : '↓ Receiving'}</span><span className={`tag ${stateTone(item.state)}`}>{item.stalled ? 'Waiting for sender' : STATE_LABEL[item.state] || item.state}</span>{item.resume && live && <span className="tag accent">Resume</span>}</div>
    </div>
    {item.state === 'awaiting-receiver' && item.code && !item.codeNeeded && <div className="code-box"><p>The receiver checked a code with you in the last 5 minutes, so they only need to accept. Waiting for them…</p></div>}
    {item.state === 'awaiting-receiver' && item.code && item.codeNeeded && <div className="code-box"><span className="code-digits" aria-label={`Code ${item.code.split('').join(' ')}`}>{item.code}</span>{item.qr && <QrCode text={item.qr} label="QR code for the receiver to scan" />}<p>Tell the receiver this code{item.qr ? ', or let them scan the QR code with fileER' : ''}. If their screen asks for a different number, stop: someone may be in between.</p></div>}
    {item.state === 'awaiting-user' && <div className="actions"><button className="btn primary small" onClick={() => onReview(item.id)}>Review and enter code</button></div>}
    {isText && item.text && <div className="message-box"><pre className="message-text">{item.text}</pre><div className="actions"><button className="btn small" onClick={() => copyText(app, item.text)}>Copy ⧉</button></div></div>}
    {!isText && (['sending', 'accepted', 'interrupted', 'partial'].includes(item.state) || item.doneBytes > 0) && <>
      <progress className="progress" max={100} value={percent} aria-label="Progress" />
      <div className="transfer-meta"><span>{formatBytes(item.doneBytes)} of {formatBytes(item.totalBytes)} · {percent}%</span>{live && item.speed > 0 && <span>{formatBytes(item.speed)}/s · {formatDuration(eta)} left</span>}</div>
    </>}
    {item.error && <div className={`warning ${['completed'].includes(item.state) ? '' : 'danger'}`} style={{ marginTop: 12, marginBottom: 0 }}>{item.error}</div>}
    {item.state === 'interrupted' && <small style={{ marginTop: 8 }}>Received chunks are kept. Resume sends only what is missing; both people confirm again with a new code.</small>}
    {!isText && <details><summary>Files</summary><ul className="file-list">{item.files.map(file => <li key={file.path + file.size} className={file.state === 'error' ? 'error' : ''}><span>{file.path}</span><span>{file.state === 'error' ? file.error : file.state === 'done' ? `✓ ${formatBytes(file.size)}` : formatBytes(file.size)}</span></li>)}{item.fileCount > item.files.length && <li><span>…and {item.fileCount - item.files.length} more</span><span /></li>}</ul></details>}
    <div className="actions">
      {outgoing && item.state === 'interrupted' && !isText && <BusyButton className="btn primary small" onClick={() => app.run(() => api(`/api/transfers/${item.id}/resume`, { method: 'POST' }))}>Resume ↻</BusyButton>}
      {outgoing && (item.state === 'failed' || (isText && item.state === 'interrupted')) && <BusyButton className="btn small" onClick={() => app.run(() => api(`/api/transfers/${item.id}/resume`, { method: 'POST' }))}>{isText ? 'Send again' : 'Try again'}</BusyButton>}
      {(live || item.state === 'interrupted') && <BusyButton className="btn danger small" onClick={() => app.run(() => api(`/api/transfers/${item.id}/cancel`, { method: 'POST' }))}>{item.state === 'awaiting-user' || item.state === 'verifying' ? 'Decline' : 'Cancel'}</BusyButton>}
    </div>
  </article>;
}

export function Transfers({ app, onReview }) {
  const { transfers } = app.state;
  const active = transfers.filter(item => LIVE.includes(item.state) || item.state === 'interrupted'), recent = transfers.filter(item => !active.includes(item));
  return <>
    <Heading title="Transfers" description="Files go straight between devices in 8 MB chunks, each checked by hash. A dropped connection can resume where it stopped." />
    {!transfers.length ? <Empty symbol="⇅" title="Nothing moving" action={<a className="btn primary" href="#devices">Choose a device ↗</a>}>Pick a device to send files. Incoming shares appear here and ask for your confirmation first.</Empty> : <div className="transfer-list">
      {active.length > 0 && <div className="section-title">Active</div>}
      {active.map(item => <Transfer key={item.direction + item.id} item={item} app={app} onReview={onReview} />)}
      {recent.length > 0 && <div className="section-title">Finished this session</div>}
      {recent.map(item => <Transfer key={item.direction + item.id} item={item} app={app} onReview={onReview} />)}
    </div>}
  </>;
}
