'use client';

import { useState } from 'react';

export function Heading({ title, description, actions }) {
  return <div className="section-heading"><div><h1>{title}</h1>{description && <p>{description}</p>}</div>{actions && <div className="actions">{actions}</div>}</div>;
}
export function BusyButton({ onClick, disabled, children, type = 'button', ...props }) {
  const [busy, setBusy] = useState(false);
  return <button {...props} type={type} disabled={disabled || busy} onClick={async event => { if (!onClick || busy) return; setBusy(true); try { await onClick(event); } finally { setBusy(false); } }}>{children}</button>;
}
export function Empty({ symbol, title, children, action }) {
  return <div className="empty-list"><div className="empty-symbol" aria-hidden="true">{symbol}</div><h3>{title}</h3><p>{children}</p>{action}</div>;
}
