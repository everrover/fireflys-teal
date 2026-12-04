// HTTPS client for talking to another fileER app. Presents this device's certificate and checks the peer's
// certificate fingerprint on every response (pinned, or learned from /v1/info and then bound by the comparison code).
import https from 'node:https';
import { normalizeFingerprint } from './protocol.js';

export class PeerError extends Error { constructor(message, status, code) { super(message); this.status = status; this.code = code; } }

export function createClient(identity) {
  const agent = new https.Agent({ keepAlive: true, maxSockets: 6, key: identity.key, cert: identity.cert, rejectUnauthorized: false, minVersion: 'TLSv1.3', maxCachedSessions: 0 }); // no resumption: every connection shows its certificate
  function request(address, method, pathname, { body, json, headers = {}, expectFingerprint, timeout = 30000 } = {}) {
    const [host, port] = splitAddress(address);
    return new Promise((resolve, reject) => {
      const payload = json !== undefined ? Buffer.from(JSON.stringify(json)) : body;
      const req = https.request({ host, port, method, path: pathname, agent, timeout, headers: { ...headers, ...(json !== undefined ? { 'content-type': 'application/json' } : {}), ...(payload ? { 'content-length': payload.length } : {}) } }, res => {
        const fingerprint = normalizeFingerprint(res.socket.getPeerCertificate()?.fingerprint256);
        if (expectFingerprint && fingerprint !== normalizeFingerprint(expectFingerprint)) { res.destroy(); reject(new PeerError('The device presented a different certificate than expected. Stopped for safety.', 0, 'fingerprint')); return; }
        const chunks = []; res.on('data', chunk => chunks.push(chunk));
        res.on('end', () => {
          let data = {}; try { data = JSON.parse(Buffer.concat(chunks).toString('utf8') || '{}'); } catch { /* non-JSON */ }
          if (res.statusCode >= 400) reject(new PeerError(data.error || `Peer answered ${res.statusCode}`, res.statusCode, data.code)); else resolve({ data, fingerprint });
        });
        res.on('error', reject);
      });
      req.on('timeout', () => req.destroy(new PeerError('The device did not answer in time.', 0, 'timeout')));
      req.on('error', error => reject(error instanceof PeerError ? error : new PeerError(networkMessage(error), 0, 'network')));
      req.end(payload);
    });
  }
  return { request, destroy: () => agent.destroy() };
}

export function splitAddress(address) {
  const value = String(address).trim();
  const v6 = value.match(/^\[(.+)\](?::(\d+))?$/);
  if (v6) return [v6[1], Number(v6[2]) || 53317];
  const parts = value.split(':');
  if (parts.length > 2) return [value, 53317]; // bare IPv6
  return [parts[0], Number(parts[1]) || 53317];
}
const networkMessage = error => ({ ECONNREFUSED: 'Connection refused. Is fileER running on that device?', EHOSTUNREACH: 'Device unreachable on this network.', ETIMEDOUT: 'Connection timed out.', ECONNRESET: 'Connection was reset.', ENOTFOUND: 'Address not found.' })[error.code] || error.message;
