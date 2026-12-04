// Local UI API. Reachable from 127.0.0.1 only (see proxy.js); the peer protocol runs on its own TLS port.
import { getEngine } from '../../../src/engine.js';

export const dynamic = 'force-dynamic';
const json = (body, status = 200) => Response.json(body, { status, headers: { 'cache-control': 'no-store' } });

async function handle(request, { params }) {
  const parts = (await params).path, method = request.method, route = `${method} /${parts.join('/')}`;
  if (method !== 'GET' && request.headers.get('origin') && new URL(request.headers.get('origin')).host !== request.headers.get('host')) return json({ error: 'Cross-origin request refused.' }, 403);
  try {
    const engine = await getEngine();
    const body = method === 'GET' || method === 'DELETE' ? {} : await request.json().catch(() => ({}));
    const id = parts[1];
    switch (true) {
      case route === 'GET /state': return json(engine.snapshot());
      case route === 'GET /browse': return json(await engine.browse(new URL(request.url).searchParams.get('path')));
      case route === 'POST /send': return json({ id: await engine.send(String(body.device || ''), Array.isArray(body.paths) ? body.paths : []) });
      case route === 'POST /send-text': return json({ id: await engine.sendText(String(body.device || ''), body.text) });
      case method === 'POST' && parts[0] === 'transfers' && parts[2] === 'cancel': await engine.cancel(id); return json({});
      case method === 'POST' && parts[0] === 'transfers' && parts[2] === 'resume': await engine.resume(id); return json({});
      case method === 'POST' && parts[0] === 'offers' && parts[2] === 'accept': await engine.acceptOffer(id, body.code, body.qr); return json({});
      case method === 'POST' && parts[0] === 'offers' && parts[2] === 'reject': await engine.rejectOffer(id); return json({});
      case route === 'POST /devices': await engine.addManual(body.address); return json({});
      case route === 'POST /devices/remove': engine.removeManual(String(body.address || '')); return json({});
      case route === 'POST /devices/refresh': await engine.refreshManual(); return json({});
      case route === 'POST /network/retry': await engine.retryNetworking(); return json({});
      case method === 'DELETE' && parts[0] === 'paired': engine.forget(id); return json({});
      case route === 'PATCH /settings': engine.updateSettings(body); return json({});
      case route === 'PATCH /identity': engine.updateIdentity(body); return json({});
      case route === 'DELETE /history': engine.clearHistory(); return json({});
      default: return json({ error: 'Not found.' }, 404);
    }
  } catch (error) {
    return json({ error: error.message || 'Something went wrong.' }, 400);
  }
}
export { handle as GET, handle as POST, handle as PATCH, handle as DELETE };
