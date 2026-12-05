import './globals.css';

export const metadata = { title: 'fileER', description: 'File sharing over a local network.', icons: { icon: '/favicon.svg' } };
export const viewport = { width: 'device-width', initialScale: 1, themeColor: '#101317' };

export default function RootLayout({ children }) {
  return <html lang="en" data-theme="dark" suppressHydrationWarning><head>{/* fileER has its own dark theme; stop Dark Reader rewriting the SVGs (it breaks hydration). */}<meta name="darkreader-lock" /><script src="/theme-init.js" /></head><body>{children}</body></html>;
}
