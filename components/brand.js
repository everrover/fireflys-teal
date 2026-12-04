'use client';

import { useEffect, useState } from 'react';

export const APP_NAME = 'fileER';

// The fileER mark (an "E" whose middle bar is an arrow), single colour so the tile can follow the theme and accent.
export function BrandIcon({ className = '' }) {
  return <svg className={`brand-icon ${className}`.trim()} viewBox="0 0 1024 1024" fill="none" stroke="currentColor" strokeWidth="88" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
    <path className="dl-d" d="M672 248H256V776H672" pathLength="1" />
    <path className="dl-arrow" d="M256 512H768M656 400L768 512L656 624" />
  </svg>;
}

// Opening animation: the E draws, the arrow slides out, then the overlay fades. Never blocks clicks; skipped for reduced motion.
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
