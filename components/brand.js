'use client';

import { useEffect, useState } from 'react';

export const APP_NAME = 'Deyli';

// The Deyli mark (an arrow into a "D"), single colour so the tile can follow the theme and accent.
export function BrandIcon({ className = '' }) {
  return <svg className={`brand-icon ${className}`.trim()} viewBox="0 0 1024 1024" fill="none" stroke="currentColor" strokeWidth="88" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
    <path className="dl-d" d="M352 232H492C668 232 792 346 792 512S668 792 492 792H352" pathLength="1" />
    <path className="dl-arrow" d="M192 512H576M464 396L580 512L464 628" />
  </svg>;
}

// Opening animation: the D draws, the arrow slides in, then the overlay fades. Never blocks clicks; skipped for reduced motion.
export function Splash() {
  const [phase, setPhase] = useState('in');
  useEffect(() => {
    if (matchMedia('(prefers-reduced-motion: reduce)').matches) { setPhase('done'); return undefined; }
    const out = setTimeout(() => setPhase('out'), 1300), done = setTimeout(() => setPhase('done'), 1750);
    return () => { clearTimeout(out); clearTimeout(done); };
  }, []);
  if (phase === 'done') return null;
  return <div className={`splash ${phase}`} aria-hidden="true"><div className="splash-inner"><span className="brand-symbol splash-mark"><BrandIcon className="animated" /></span><span className="splash-name">{APP_NAME}</span></div></div>;
}
