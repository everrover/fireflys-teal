import { NextResponse } from 'next/server';

// The desktop UI and its API are for this computer only. Other devices reach the peer port (TLS), never this one.
export function proxy(request) {
  if (!/^(localhost|127\.0\.0\.1|\[::1\])(?::\d+)?$/.test(request.headers.get('host') || '')) return NextResponse.json({ error: 'This app accepts localhost connections only.' }, { status: 403 });
  const response = NextResponse.next();
  response.headers.set('X-Content-Type-Options', 'nosniff');
  response.headers.set('Referrer-Policy', 'no-referrer');
  response.headers.set('X-Frame-Options', 'DENY');
  return response;
}
export const config = { matcher: ['/((?!_next/static|_next/image|favicon.svg).*)'] };
