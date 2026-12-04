'use client';

import { BusyButton, Empty, Heading } from './ui.js';
import { STATE_LABEL, api, formatBytes, stateTone } from './format.js';
import { copyText } from './dialogs.js';

export function History({ app }) {
  const { history } = app.state;
  return <>
    <Heading title="History" description="Finished, declined and failed shares on this device. File contents are not kept here; messages are, on this device only, until you clear the history." actions={history.length > 0 && <BusyButton className="btn small" onClick={() => confirm('Clear the share history on this device?') && app.run(() => api('/api/history', { method: 'DELETE' }))}>Clear history</BusyButton>} />
    {!history.length ? <Empty symbol="◷" title="No history yet">Shares you send or receive will be listed here.</Empty> : <div className="table-wrap"><table className="history-table">
      <thead><tr><th>When</th><th>Device</th><th>What</th><th className="hide-narrow">Size</th><th>Result</th></tr></thead>
      <tbody>{history.map(entry => <tr key={entry.id}>
        <td>{new Date(entry.at).toLocaleString()}</td>
        <td>{entry.direction === 'out' ? '↑' : '↓'} {entry.peer.emoji} {entry.peer.name}</td>
        <td>{entry.kind === 'text' ? <>Message{entry.text && <><div className="names message-snippet">{entry.text.slice(0, 140)}{entry.text.length > 140 ? '…' : ''}</div><button className="btn text small" onClick={() => copyText(app, entry.text)}>Copy</button></>}</> : <>{entry.files}<div className="names">{entry.names.join(', ')}{entry.files > entry.names.length ? '…' : ''}</div></>}</td>
        <td className="hide-narrow">{formatBytes(entry.bytes)}</td>
        <td><span className={`tag ${stateTone(entry.state)}`}>{STATE_LABEL[entry.state] || entry.state}</span>{entry.error && <div className="names">{entry.error}</div>}</td>
      </tr>)}</tbody>
    </table></div>}
  </>;
}
