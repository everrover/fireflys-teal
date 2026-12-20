// The fileER engine: one per desktop app. It is both server (receives offers and chunks over mutual TLS) and client
// (sends offers and chunks). The Next.js UI talks to it through app/api routes on 127.0.0.1 only.
import fs from 'node:fs';
import fsp from 'node:fs/promises';
import https from 'node:https';
import os from 'node:os';
import path from 'node:path';
import { constants as cryptoConstants, createHash, randomBytes, randomUUID, timingSafeEqual } from 'node:crypto';
import { Bonjour } from 'bonjour-service';
import { loadIdentity, saveIdentity } from './identity.js';
import { createClient, splitAddress } from './peer-client.js';
import { CODE_TIMEOUTS, dataDir, defaultSettings, loadJson, saveJson } from './store.js';
import { CHUNK_SIZE, FEATURES, MAX_PARALLEL, MAX_TEXT, PROTOCOL_VERSION, SERVICE_TYPE, chunkCount, chunkRange, commitment, comparisonCode, newSecret, normalizeFingerprint, parseQrPayload, qrPayload, qrProof, randomName, safeSegments } from './protocol.js';

const STAGING = '.deyli-staging';
const OFFER_TTL = 10 * 60 * 1000, PARTIAL_TTL = 7 * 864e5, FAIL_WINDOW = 10 * 60 * 1000, FAIL_LIMIT = 3;
// After the receiver types a correct code, further shares from the same device (same id and same TLS key) need no code for this long.
const CODE_WINDOW = 5 * 60 * 1000;
// How much longer than the receiver's code timer a sender keeps waiting, so the receiver's own answer arrives first.
const CODE_GRACE = 30 * 1000;
// How long a sender waits for the receiver, from the codeTtl (ms) in its reveal answer: 0 = no timer, absent = an older app.
const answerWait = ttl => ttl === 0 ? Infinity : Number.isFinite(ttl) && ttl > 0 ? Math.min(ttl, Math.max(...CODE_TIMEOUTS) * 60000) + CODE_GRACE : OFFER_TTL;
const MAX_FILES = 50000, MAX_JSON = 16 * 1024 * 1024;
const now = () => Date.now();
const sameDrive = (a, b) => { try { return fs.statSync(a).dev === fs.statSync(b).dev; } catch { return false; } };
// Rename when staging and destination share a drive; otherwise copy (never over an existing file) and remove the partial.
async function moveInto(from, to) {
  try { await fsp.rename(from, to); } catch (error) {
    if (error.code !== 'EXDEV') throw error;
    try { await fsp.copyFile(from, to, fs.constants.COPYFILE_EXCL); } catch (copyError) { if (copyError.code !== 'EEXIST') await fsp.rm(to, { force: true }).catch(() => {}); throw copyError; }
    await fsp.rm(from, { force: true });
  }
}
// Device type for /v1/info and the TXT key `os`: windows, macos or linux (Android and iOS apps send their own).
export const PLATFORM = { win32: 'windows', darwin: 'macos' }[process.platform] || 'linux';
export const normalizePlatform = raw => { const value = String(raw || '').toLowerCase(); return ({ win32: 'windows', darwin: 'macos', mac: 'macos' })[value] || (['windows', 'macos', 'linux', 'ios', 'ipados', 'android'].includes(value) ? value : value ? 'linux' : ''); };
// "~", "~/x" or "~\x" (Windows) means the home folder.
const expandHome = value => String(value).replace(/^~(?=$|[\\/])/, os.homedir());
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
const sha = value => createHash('sha256').update(value).digest('hex');
const sameSecret = (a, b) => { const x = Buffer.from(String(a)), y = Buffer.from(String(b)); return x.length === y.length && timingSafeEqual(x, y); };

class HttpError extends Error { constructor(status, message, code) { super(message); this.status = status; this.code = code; } }

export class Engine {
  constructor({ dir = dataDir(), settings = {}, retryAttempts = 6 } = {}) {
    this.dir = dir; this.retryAttempts = retryAttempts;
    this.settings = { ...defaultSettings(), ...loadJson(dir, 'settings.json', {}), ...settings };
    if (!CODE_TIMEOUTS.includes(this.settings.codeTimeout)) this.settings.codeTimeout = defaultSettings().codeTimeout;
    this.paired = loadJson(this.dir, 'paired.json', {});
    this.history = loadJson(this.dir, 'history.json', []);
    this.discovered = new Map();
    this.manual = new Map();
    this.outgoing = new Map();
    this.incoming = new Map();
    this.failures = new Map();
    this.verified = new Map(); // sender fingerprint -> { id, at } of the last correctly typed code (memory only)
    this.status = { peer: 'starting', error: '', port: this.settings.peerPort, discovery: 'off' };
    this.version = 0;
  }

  async start() {
    this.identity = await loadIdentity(this.dir);
    this.client = createClient(this.identity);
    await this.listen();
    this.startDiscovery();
    this.timer = setInterval(() => this.tick(), 15000); this.timer.unref?.();
    void this.refreshManual();
    void this.expirePartials();
    return this;
  }

  touch() { this.version++; }

  // ---------- Server ----------
  // If the receiving port cannot be opened (or the server fails later), try again after 2, 4, 8 … 30 s,
  // so a port freed by another app or a network that comes back after sleep is picked up without a restart.
  scheduleRelisten() {
    if (this.stopped || this.relistenTimer) return;
    this.relistenAttempts = (this.relistenAttempts || 0) + 1;
    const delay = Math.min(30000, 1000 * 2 ** Math.min(this.relistenAttempts, 5));
    this.status = { ...this.status, retryAt: now() + delay }; this.touch();
    this.relistenTimer = setTimeout(async () => {
      this.relistenTimer = null;
      if (this.stopped || this.status.peer === 'listening') return;
      await this.listen(); if (this.status.peer === 'listening') this.startDiscovery();
    }, delay);
    this.relistenTimer.unref?.();
  }
  // Retry button in the UI: restart whatever is not working now.
  async retryNetworking() {
    clearTimeout(this.relistenTimer); this.relistenTimer = null; this.relistenAttempts = 0;
    if (this.status.peer !== 'listening') await this.listen();
    if (this.status.peer === 'listening') this.startDiscovery();
    void this.refreshManual();
  }

  listen() {
    this.stopped = false;
    return new Promise(resolve => {
      this.server?.close();
      const server = https.createServer({ key: this.identity.key, cert: this.identity.cert, requestCert: true, rejectUnauthorized: false, minVersion: 'TLSv1.3', secureOptions: cryptoConstants.SSL_OP_NO_TICKET }, (req, res) => this.handle(req, res));
      server.keepAliveTimeout = 30000;
      server.on('error', error => {
        if (this.server !== server) return; // an old server being replaced
        this.status = { ...this.status, peer: 'error', error: error.code === 'EADDRINUSE' ? `Port ${this.settings.peerPort} is in use. Choose another in Settings › Network.` : error.message }; this.touch(); resolve();
        this.scheduleRelisten();
      });
      server.listen(this.settings.peerPort, '0.0.0.0', () => { this.relistenAttempts = 0; this.status = { ...this.status, peer: 'listening', error: '', port: this.settings.peerPort, retryAt: 0 }; this.touch(); resolve(); });
      this.server = server;
    });
  }

  async handle(req, res) {
    const send = (status, body) => { if (res.headersSent) return; const data = Buffer.from(JSON.stringify(body)); res.writeHead(status, { 'content-type': 'application/json', 'content-length': data.length }); res.end(data); };
    try {
      const cert = req.socket.getPeerCertificate?.();
      const peer = { fingerprint: normalizeFingerprint(cert?.fingerprint256), address: req.socket.remoteAddress?.replace(/^::ffff:/, '') };
      if (!peer.fingerprint) throw new HttpError(401, 'A client certificate is required.');
      const url = new URL(req.url, 'https://peer'), parts = url.pathname.split('/').filter(Boolean);
      if (parts[0] !== 'v1') throw new HttpError(404, 'Unknown endpoint.');
      if (req.method === 'GET' && parts[1] === 'info' && parts.length === 2) return send(200, this.info());
      if (parts[1] !== 'offers') throw new HttpError(404, 'Unknown endpoint.');
      if (req.method === 'POST' && parts.length === 2) return send(200, await this.receiveOffer(await readJson(req), peer));
      const offer = this.incoming.get(parts[2]);
      if (!offer || offer.senderFingerprint !== peer.fingerprint) throw new HttpError(404, 'No such share.', 'unknown-share');
      if (req.method === 'POST' && parts[3] === 'reveal' && parts.length === 4) return send(200, this.receiveReveal(offer, await readJson(req)));
      if (req.method === 'GET' && parts.length === 3) return send(200, this.offerStatus(offer));
      if (req.method === 'POST' && parts[3] === 'cancel' && parts.length === 4) { await this.closeIncoming(offer, 'cancelled', 'The sender cancelled.'); return send(200, {}); }
      if (parts[3] === 'files' && parts.length >= 6) {
        this.authorize(offer, req);
        const file = offer.files.find(item => item.id === parts[4]);
        if (!file) throw new HttpError(404, 'No such file.');
        if (req.method === 'PUT' && parts[5] === 'chunks' && parts.length === 7) return send(200, await this.receiveChunk(offer, file, Number(parts[6]), req));
        if (req.method === 'POST' && parts[5] === 'finish' && parts.length === 6) return send(200, await this.finishFile(offer, file));
        if (req.method === 'POST' && parts[5] === 'abort' && parts.length === 6) { const body = await readJson(req); await this.failFile(offer, file, String(body.reason || 'The sender stopped this file.').slice(0, 300)); return send(200, {}); }
      }
      throw new HttpError(404, 'Unknown endpoint.');
    } catch (error) {
      req.resume();
      send(error.status || 500, { error: error.status ? error.message : 'Internal error.', code: error.code });
      if (!error.status && error.code !== 'ECONNRESET' && error.message !== 'aborted') console.error('[deyli]', error);
    }
  }

  info() { return { protocol: PROTOCOL_VERSION, id: this.identity.id, name: this.identity.name, emoji: this.identity.emoji, fingerprint: this.identity.fingerprint, platform: PLATFORM, features: FEATURES }; }

  rateLimited(peer) {
    const recent = [...(this.failures.get(peer.fingerprint) || []), ...(this.failures.get(peer.address) || [])].filter(time => now() - time < FAIL_WINDOW);
    return recent.length >= FAIL_LIMIT;
  }
  recordFailure(fingerprint, address) {
    for (const key of [fingerprint, address]) if (key) this.failures.set(key, [...(this.failures.get(key) || []).filter(time => now() - time < FAIL_WINDOW), now()]);
  }

  async receiveOffer(body, peer) {
    if (Number(body.protocol) !== PROTOCOL_VERSION) throw new HttpError(400, `Unsupported protocol version ${body.protocol}. This device speaks ${PROTOCOL_VERSION}.`, 'protocol');
    if (this.rateLimited(peer)) throw new HttpError(429, 'Too many failed checks. Try again in a few minutes.', 'rate-limited');
    const sender = { id: String(body.sender?.id || '').slice(0, 64), name: String(body.sender?.name || 'Unknown device').slice(0, 60), emoji: String(body.sender?.emoji || '📦').slice(0, 8) };
    const pinned = this.paired[sender.id];
    if (pinned && pinned.fingerprint !== peer.fingerprint) throw new HttpError(403, 'This device name is known with a different key. Blocked. Remove the pairing on the receiver to share again.', 'key-changed');
    const shareId = String(body.shareId || '');
    if (!/^[a-f0-9-]{16,64}$/i.test(shareId)) throw new HttpError(400, 'Invalid share id.');
    if (!/^[a-f0-9]{64}$/.test(String(body.commit))) throw new HttpError(400, 'Invalid commitment.');
    const isText = body.kind === 'text';
    if (isText && (typeof body.text !== 'string' || !body.text.length || body.text.length > MAX_TEXT)) throw new HttpError(400, 'A text message needs 1 to 65,536 characters.');
    if (!isText && (!Array.isArray(body.files) || !body.files.length || body.files.length > MAX_FILES)) throw new HttpError(400, 'An offer needs between 1 and 50,000 files.');
    const files = (isText ? [] : body.files).map((file, index) => {
      const size = Number(file.size);
      if (!Number.isSafeInteger(size) || size < 0) throw new HttpError(400, 'Invalid file size.');
      const segments = safeSegments(file.path || file.name);
      return { id: String(file.id || index).slice(0, 64), segments, path: segments.join('/'), name: segments.at(-1), size, modified: Number(file.modified) || 0, chunks: new Set(), state: 'pending', error: '' };
    });
    if (new Set(files.map(file => file.id)).size !== files.length) throw new HttpError(400, 'Duplicate file ids.');
    const existing = this.incoming.get(shareId);
    if (existing && existing.senderFingerprint !== peer.fingerprint) throw new HttpError(409, 'Share id in use.');
    if (existing) await this.closeIncoming(existing, null);
    const offer = {
      id: shareId, direction: 'in', kind: isText ? 'text' : 'files', text: isText ? body.text : '', sender, senderFingerprint: peer.fingerprint, address: peer.address, files, commit: String(body.commit), receiverSecret: newSecret(),
      state: 'verifying', createdAt: now(), updatedAt: now(), totalBytes: files.reduce((sum, file) => sum + file.size, 0), doneBytes: 0, resume: false, handles: new Map(), lastChunkAt: 0, error: '',
    };
    offer.resume = isText ? false : this.loadResume(offer);
    this.incoming.set(shareId, offer); this.touch();
    return { shareId, nonce: offer.receiverSecret, receiver: { id: this.identity.id, name: this.identity.name, emoji: this.identity.emoji } };
  }

  receiveReveal(offer, body) {
    if (offer.state !== 'verifying') throw new HttpError(409, 'This share is not waiting for verification.');
    const secret = String(body.secret || '');
    if (!/^[a-f0-9]{64}$/.test(secret) || commitment(secret) !== offer.commit) {
      this.recordFailure(offer.senderFingerprint, offer.address);
      offer.state = 'failed'; offer.error = 'The sender’s number did not match its commitment. The share was stopped.'; this.toHistory(offer); this.touch();
      throw new HttpError(400, offer.error, 'commit-mismatch');
    }
    const inputs = { senderSecret: secret, receiverSecret: offer.receiverSecret, senderFingerprint: offer.senderFingerprint, receiverFingerprint: this.identity.fingerprint };
    offer.code = comparisonCode(inputs); offer.qrProof = qrProof(inputs);
    offer.codeWaivedUntil = this.codeWaivedUntil(offer);
    // The code's timer starts now, with the setting as it is now. This device enforces it; the sender is only told.
    const codeTtl = this.settings.codeTimeout * 60000;
    offer.codeExpiresAt = codeTtl ? now() + codeTtl : 0;
    offer.state = 'awaiting-user'; offer.updatedAt = now(); this.touch();
    return { ok: true, codeNeeded: !offer.codeWaivedUntil, codeTtl };
  }

  // Expires an unanswered offer: before the code exists after 10 minutes, afterwards when the code's timer ends (if any).
  expireIfDue(offer) {
    const due = offer.state === 'verifying' ? now() - offer.createdAt > OFFER_TTL : offer.state === 'awaiting-user' && offer.codeExpiresAt > 0 && now() >= offer.codeExpiresAt;
    if (!due) return;
    offer.error = offer.state === 'verifying' ? 'Not answered within 10 minutes.' : offer.codeWaivedUntil ? 'The share was not accepted in time. Send it again.' : 'The code expired before it was entered. Send again to get a new one.';
    offer.state = 'expired'; offer.updatedAt = now(); this.toHistory(offer); this.touch();
  }

  // The 5-minute window counts from the last typed code; shares accepted without a code do not extend it.
  codeWaivedUntil(offer) {
    const last = this.verified.get(offer.senderFingerprint);
    const until = last && last.id === offer.sender.id && this.paired[offer.sender.id]?.fingerprint === offer.senderFingerprint ? last.at + CODE_WINDOW : 0;
    return until > now() ? until : 0;
  }

  offerStatus(offer) {
    this.expireIfDue(offer);
    // On the wire an expired offer is "failed", which senders of every version stop on.
    const base = { state: offer.state === 'expired' ? 'failed' : offer.state, error: offer.error || undefined };
    if (offer.state !== 'accepted' && offer.state !== 'completed') return base;
    return { ...base, token: offer.token, have: Object.fromEntries(offer.files.map(file => [file.id, file.state === 'done' ? 'done' : [...file.chunks]])) };
  }

  authorize(offer, req) {
    if (offer.state !== 'accepted') throw new HttpError(410, offer.state === 'cancelled' ? 'The receiver cancelled.' : 'This share is not active.', 'inactive');
    const token = String(req.headers.authorization || '').replace(/^Bearer /, '');
    if (!sameSecret(token, offer.token)) throw new HttpError(401, 'Invalid share token.');
  }

// Partials live in a .deyli-staging subfolder of the chosen staging folder (default: the destination), never loose in it,
  // so expiring old partials can only ever delete fileER's own share folders.
  stagingRoot() { return path.join(this.settings.staging || this.settings.destination, STAGING); }
  stagingDir(offer) { return path.join(this.stagingRoot(), offer.id); }
  partPath(offer, file) { return path.join(this.stagingDir(offer), `${sha(file.id).slice(0, 24)}.part`); }

  loadResume(offer) {
    try {
      const manifest = JSON.parse(fs.readFileSync(path.join(this.stagingDir(offer), 'manifest.json'), 'utf8'));
      if (manifest.senderFingerprint !== offer.senderFingerprint) return false;
      let any = false;
      for (const file of offer.files) {
        const saved = manifest.files?.[file.id];
        if (!saved || saved.size !== file.size || saved.modified !== file.modified || !fs.existsSync(this.partPath(offer, file))) continue;
        for (const index of saved.chunks || []) file.chunks.add(index);
        if (saved.done) file.state = 'done';
        any ||= file.chunks.size > 0 || saved.done;
      }
      offer.doneBytes = offer.files.reduce((sum, file) => sum + doneBytesOf(file), 0);
      return any;
    } catch { return false; }
  }
  writeManifest(offer) {
    const manifest = { senderFingerprint: offer.senderFingerprint, sender: offer.sender, createdAt: offer.createdAt, files: Object.fromEntries(offer.files.map(file => [file.id, { size: file.size, modified: file.modified, chunks: [...file.chunks], done: file.state === 'done' }])) };
    const file = path.join(this.stagingDir(offer), 'manifest.json');
    fs.writeFileSync(`${file}.tmp`, JSON.stringify(manifest)); fs.renameSync(`${file}.tmp`, file);
  }

  // Receiver's user accepts: the typed code must match, there must be free space, then a token for this share only is issued.
  // `scanned` is the text of a QR code from the sender's screen; it replaces typing the code and is checked at full strength.
  async acceptOffer(id, typedCode, scanned) {
    const offer = this.incoming.get(id);
    if (offer) this.expireIfDue(offer);
    if (offer?.state === 'expired') throw new Error(offer.error);
    if (!offer || offer.state !== 'awaiting-user') throw new Error('This share is no longer waiting for you.');
    const qr = scanned ? parseQrPayload(scanned) : null;
    if (scanned && !qr) throw new Error('That is not a fileER QR code.');
    if (qr && qr.shareId !== offer.id) throw new Error('That QR code belongs to another share. Scan the one shown for this share.');
    const typed = String(typedCode || '').trim(), waived = !qr && !typed && offer.codeWaivedUntil > now();
    const verified = qr ? sameSecret(qr.proof, offer.qrProof) : typed === offer.code;
    if (!waived && !verified) {
      this.recordFailure(offer.senderFingerprint, offer.address);
      offer.state = 'failed'; offer.error = qr ? 'The QR code did not match. The share was stopped; someone may be interfering. Ask the sender to try again.' : 'The code did not match. The share was stopped; someone may be interfering. Ask the sender to try again.';
      this.toHistory(offer); this.touch();
      throw new Error(offer.error);
    }
    if (offer.kind === 'text') {
      // Nothing to stage or write: the message is shown and kept in history on this device.
      this.pin(offer.sender, offer.senderFingerprint);
      if (!waived) this.verified.set(offer.senderFingerprint, { id: offer.sender.id, at: now() });
      offer.token = randomBytes(32).toString('hex'); offer.state = 'completed'; offer.updatedAt = now(); this.toHistory(offer); this.touch();
      return;
    }
    fs.mkdirSync(this.stagingDir(offer), { recursive: true });
    const remaining = offer.totalBytes - offer.doneBytes;
    // Staging needs room for what is left to receive; a destination on another drive also needs room for the finished copies.
    const margin = 64 * 1024 * 1024, free = dir => { const stats = fs.statfsSync(dir); return stats.bavail * stats.bsize; };
    fs.mkdirSync(this.settings.destination, { recursive: true });
    const lacking = free(this.stagingRoot()) < remaining + margin ? `Not enough free space in the staging folder: ${formatBytes(remaining)} needed.`
      : !sameDrive(this.stagingRoot(), this.settings.destination) && free(this.settings.destination) < offer.totalBytes + margin ? `Not enough free space in the destination: ${formatBytes(offer.totalBytes)} needed.` : '';
    if (lacking) { offer.state = 'failed'; offer.error = lacking; this.toHistory(offer); this.touch(); throw new Error(offer.error); }
    for (const file of offer.files) if (!fs.existsSync(this.partPath(offer, file))) fs.closeSync(fs.openSync(this.partPath(offer, file), 'w'));
    this.writeManifest(offer);
    this.pin(offer.sender, offer.senderFingerprint);
    if (!waived) this.verified.set(offer.senderFingerprint, { id: offer.sender.id, at: now() });
    offer.token = randomBytes(32).toString('hex'); offer.state = 'accepted'; offer.updatedAt = now(); offer.lastChunkAt = now(); this.touch();
  }
  async rejectOffer(id) {
    const offer = this.incoming.get(id);
    if (!offer) return;
    if (['verifying', 'awaiting-user'].includes(offer.state)) { offer.state = 'rejected'; offer.error = 'Declined.'; this.toHistory(offer); this.touch(); }
    else await this.closeIncoming(offer, 'cancelled', 'You cancelled.');
  }

  async handleFor(offer, file) {
    if (!offer.handles.has(file.id)) offer.handles.set(file.id, fsp.open(this.partPath(offer, file), 'r+'));
    return offer.handles.get(file.id);
  }

  // Streams one chunk to its offset while hashing; the chunk is recorded only when the hash matches.
  async receiveChunk(offer, file, index, req) {
    if (file.state !== 'pending') throw new HttpError(409, `This file is ${file.state}.`);
    const { start, end } = chunkRange(file.size, index);
    if (!Number.isInteger(index) || index < 0 || index >= chunkCount(file.size)) throw new HttpError(400, 'Invalid chunk index.');
    const expected = String(req.headers['x-deyli-sha256'] || '');
    if (Number(req.headers['content-length']) !== end - start) throw new HttpError(400, 'Chunk has the wrong length.');
    const handle = await this.handleFor(offer, file), hash = createHash('sha256');
    let position = start;
    for await (const piece of req) {
      if (position + piece.length > end) throw new HttpError(400, 'Chunk is too long.');
      hash.update(piece);
      await handle.write(piece, 0, piece.length, position);
      position += piece.length;
    }
    if (position !== end) throw new HttpError(400, 'Chunk was cut short.');
    if (hash.digest('hex') !== expected) throw new HttpError(422, 'Chunk hash mismatch.', 'hash');
    if (!file.chunks.has(index)) { file.chunks.add(index); offer.doneBytes += end - start; }
    offer.lastChunkAt = now(); this.sample(offer);
    this.writeManifest(offer);
    this.touch();
    return { ok: true };
  }

  async finishFile(offer, file) {
    if (file.state === 'done') return { name: file.finalPath ? path.relative(this.settings.destination, file.finalPath) : file.path };
    const total = chunkCount(file.size);
    for (let i = 0; i < total; i++) if (!file.chunks.has(i)) throw new HttpError(409, `Chunk ${i} is missing.`, 'missing');
    const handle = await offer.handles.get(file.id);
    if (handle) { await handle.sync(); await handle.close(); offer.handles.delete(file.id); }
    if ((await fsp.stat(this.partPath(offer, file))).size !== file.size) throw new HttpError(409, 'Size mismatch after writing.');
    const target = await uniquePath(path.join(this.settings.destination, ...file.segments));
    await fsp.mkdir(path.dirname(target), { recursive: true });
    await moveInto(this.partPath(offer, file), target);
    file.state = 'done'; file.finalPath = target; this.writeManifest(offer); this.touch();
    if (offer.files.every(item => item.state !== 'pending')) await this.closeIncoming(offer, offer.files.some(item => item.state === 'error') ? 'partial' : 'completed');
    return { name: path.relative(this.settings.destination, target) };
  }

  async failFile(offer, file, reason) {
    if (file.state !== 'pending') return;
    const handle = await offer.handles.get(file.id)?.catch(() => null); if (handle) { await handle.close().catch(() => {}); } offer.handles.delete(file.id);
    await fsp.rm(this.partPath(offer, file), { force: true });
    offer.doneBytes -= doneBytesOf(file); file.chunks.clear(); file.state = 'error'; file.error = reason; this.touch();
    if (offer.files.every(item => item.state !== 'pending')) await this.closeIncoming(offer, 'partial');
  }

  async closeIncoming(offer, state, error = '') {
    for (const pending of offer.handles.values()) { const handle = await pending.catch(() => null); await handle?.close().catch(() => {}); }
    offer.handles.clear();
    if (state === 'cancelled' || state === 'completed' || state === 'partial') await fsp.rm(this.stagingDir(offer), { recursive: true, force: true }).catch(() => {});
    if (!state) { this.incoming.delete(offer.id); return; }
    offer.state = state; offer.error = error; offer.updatedAt = now(); this.toHistory(offer); this.touch();
  }

  // ---------- Sender ----------
  async collectFiles(paths) {
    const files = [];
    const add = async (absolute, relative) => {
      const stat = await fsp.lstat(absolute);
      if (stat.isSymbolicLink()) return;
      if (stat.isDirectory()) { for (const name of (await fsp.readdir(absolute)).sort()) if (name !== STAGING && name !== '.DS_Store') await add(path.join(absolute, name), `${relative}/${name}`); return; }
      if (!stat.isFile()) return;
      if (files.length >= MAX_FILES) throw new Error('Too many files in one share (limit 50,000).');
      files.push({ id: String(files.length), abs: absolute, path: relative, name: path.basename(absolute), size: stat.size, modified: Math.floor(stat.mtimeMs), state: 'pending', sent: new Set(), error: '' });
    };
    for (const item of paths) { const absolute = path.resolve(String(item)); await add(absolute, path.basename(absolute)); }
    if (!files.length) throw new Error('Nothing to send: choose at least one file or a folder with files.');
    return files;
  }

  deviceByKey(key) {
    return this.devices().find(device => device.key === key) || (key.startsWith('addr:') ? { key, address: key.slice(5) } : null);
  }

  async send(deviceKey, paths) {
    const device = this.deviceByKey(deviceKey);
    if (!device?.address) throw new Error('That device is not reachable right now.');
    const files = await this.collectFiles(paths);
    const transfer = { id: randomUUID(), direction: 'out', device: { ...device }, files, state: 'connecting', code: '', error: '', createdAt: now(), updatedAt: now(), totalBytes: files.reduce((sum, file) => sum + file.size, 0), doneBytes: 0 };
    this.outgoing.set(transfer.id, transfer); this.touch();
    void this.runOutgoing(transfer);
    return transfer.id;
  }

  // A text message: same offer, code check and pinning as files, but the text travels in the offer and nothing is written to disk.
  async sendText(deviceKey, text) {
    const device = this.deviceByKey(deviceKey);
    if (!device?.address) throw new Error('That device is not reachable right now.');
    const message = String(text ?? '');
    if (!message.trim()) throw new Error('Type a message first.');
    if (message.length > MAX_TEXT) throw new Error('A message can be up to 65,536 characters. Send longer text as a file.');
    const transfer = { id: randomUUID(), direction: 'out', kind: 'text', text: message, device: { ...device }, files: [], state: 'connecting', code: '', error: '', createdAt: now(), updatedAt: now(), totalBytes: Buffer.byteLength(message), doneBytes: 0 };
    this.outgoing.set(transfer.id, transfer); this.touch();
    void this.runOutgoing(transfer);
    return transfer.id;
  }

  async resume(id) {
    const transfer = this.outgoing.get(id);
    if (!transfer || !['interrupted', 'failed'].includes(transfer.state)) throw new Error('This transfer cannot be resumed.');
    if (transfer.kind === 'text') { this.outgoing.delete(id); transfer.id = randomUUID(); this.outgoing.set(transfer.id, transfer); } // a message is simply offered again, as a new share
    const device = this.devices().find(item => item.id && item.id === transfer.device.id) || transfer.device;
    transfer.device = { ...transfer.device, address: device.address || transfer.device.address };
    void this.runOutgoing(transfer);
  }

  async cancel(id) {
    const transfer = this.outgoing.get(id);
    if (transfer) {
      transfer.cancelled = true;
      if (!['completed', 'partial', 'failed', 'rejected', 'cancelled'].includes(transfer.state)) {
        transfer.state = 'cancelled'; transfer.error = 'You cancelled.'; this.toHistory(transfer); this.touch();
        this.client.request(transfer.device.address, 'POST', `/v1/offers/${transfer.id}/cancel`, { json: {}, expectFingerprint: transfer.device.fingerprint, timeout: 5000 }).catch(() => {});
      }
      return;
    }
    await this.rejectOffer(id);
  }

  setOut(transfer, patch) { Object.assign(transfer, patch, { updatedAt: now() }); this.touch(); }

  async runOutgoing(transfer) {
    const { request } = this.client;
    transfer.cancelled = false;
    try {
      this.setOut(transfer, { state: 'connecting', error: '', code: '' });
      const { data: info, fingerprint } = await request(transfer.device.address, 'GET', '/v1/info');
      if (info.protocol !== PROTOCOL_VERSION) throw new Error(`The other device speaks protocol ${info.protocol}; this one speaks ${PROTOCOL_VERSION}. Update both apps.`);
      if (info.fingerprint !== fingerprint) throw new Error('The device’s announced key does not match its certificate. Stopped.');
      if (info.id === this.identity.id) throw new Error('That address is this device.');
      const pinned = this.paired[info.id];
      if (pinned && pinned.fingerprint !== fingerprint) throw new Error(`${info.name} is paired with a different key. Blocked. If the other device was reinstalled, remove it in Settings › Paired devices.`);
      if (transfer.device.fingerprint && transfer.device.id === info.id && transfer.device.fingerprint !== fingerprint) throw new Error('This device’s key changed since the transfer started. Stopped.');
      if (transfer.kind === 'text' && !(info.features || []).includes('text')) throw new Error(`${info.name} has an older fileER that cannot receive messages yet. Update it, or send the text as a file.`);
      transfer.device = { ...transfer.device, id: info.id, name: info.name, emoji: info.emoji, fingerprint };
      const secret = newSecret(), expect = { expectFingerprint: fingerprint };
      const offer = await request(transfer.device.address, 'POST', '/v1/offers', { ...expect, json: { protocol: PROTOCOL_VERSION, shareId: transfer.id, sender: { id: this.identity.id, name: this.identity.name, emoji: this.identity.emoji }, files: transfer.files.map(({ id, path: relative, size, modified }) => ({ id, path: relative, size, modified })), ...(transfer.kind === 'text' ? { kind: 'text', text: transfer.text } : {}), commit: commitment(secret) } });
      const revealed = await request(transfer.device.address, 'POST', `/v1/offers/${transfer.id}/reveal`, { ...expect, json: { secret } });
      const inputs = { senderSecret: secret, receiverSecret: offer.data.nonce, senderFingerprint: this.identity.fingerprint, receiverFingerprint: fingerprint };
      const code = comparisonCode(inputs), qr = qrPayload(transfer.id, qrProof(inputs));
      this.setOut(transfer, { state: 'awaiting-receiver', code, qr, codeNeeded: revealed.data?.codeNeeded !== false });
      let status;
      const wait = answerWait(revealed.data?.codeTtl);
      for (const started = now(); ;) {
        if (transfer.cancelled) return;
        if (now() - started > wait) throw new Error('The receiver did not answer in time.');
        await sleep(900);
        status = (await request(transfer.device.address, 'GET', `/v1/offers/${transfer.id}`, expect)).data;
        if (status.state === 'accepted') break;
        if (status.state === 'completed' && transfer.kind === 'text') { this.pin(transfer.device, fingerprint); this.setOut(transfer, { state: 'completed', doneBytes: transfer.totalBytes }); this.toHistory(transfer); return; }
        if (status.state === 'rejected') { this.setOut(transfer, { state: 'rejected', error: 'The receiver declined.' }); this.toHistory(transfer); return; }
        if (['failed', 'cancelled'].includes(status.state)) { this.setOut(transfer, { state: status.state === 'failed' ? 'failed' : 'cancelled', error: status.error || 'The receiver stopped the share.' }); this.toHistory(transfer); return; }
      }
      this.pin(transfer.device, fingerprint);
      await this.transferChunks(transfer, status, expect);
    } catch (error) {
      if (transfer.cancelled) return;
      if (error.status === 410) { this.setOut(transfer, { state: 'cancelled', error: error.message }); this.toHistory(transfer); return; }
      const network = ['network', 'timeout'].includes(error.code);
      const interrupted = network && transfer.state === 'sending';
      this.setOut(transfer, { state: interrupted ? 'interrupted' : 'failed', error: error.message });
      if (!interrupted) this.toHistory(transfer);
    }
  }

  async transferChunks(transfer, status, expect) {
    const { request } = this.client, token = status.token, address = transfer.device.address;
    const queue = [];
    for (const file of transfer.files) {
      file.sent = new Set(); file.error = '';
      const have = status.have[file.id];
      if (have === 'done') { file.state = 'done'; continue; }
      if (file.state === 'error') file.state = 'pending';
      for (const index of have || []) file.sent.add(index);
      for (let i = 0; i < chunkCount(file.size); i++) if (!file.sent.has(i)) queue.push([file, i]);
    }
    transfer.doneBytes = transfer.files.reduce((sum, file) => sum + (file.state === 'done' ? file.size : doneBytesOf({ size: file.size, chunks: file.sent })), 0);
    this.setOut(transfer, { state: 'sending', error: '' });
    const auth = { authorization: `Bearer ${token}` };
    const finish = async file => {
      if (file.state !== 'pending' || file.sent.size !== chunkCount(file.size)) return;
      file.state = 'finishing';
      await retry(() => request(address, 'POST', `/v1/offers/${transfer.id}/files/${file.id}/finish`, { ...expect, headers: auth, json: {} }), transfer, this.retryAttempts);
      file.state = 'done'; this.touch();
    };
    const abortFile = async (file, reason) => {
      file.state = 'error'; file.error = reason; this.touch();
      await request(address, 'POST', `/v1/offers/${transfer.id}/files/${file.id}/abort`, { ...expect, headers: auth, json: { reason } }).catch(() => {});
    };
    for (const file of transfer.files) if (file.size === 0) await finish(file);
    let fatal = null;
    const worker = async () => {
      while (queue.length && !transfer.cancelled && !fatal) {
        const [file, index] = queue.shift();
        if (file.state !== 'pending') continue;
        const handle = await fsp.open(file.abs, 'r').catch(() => null);
        try {
          const stat = handle && await handle.stat();
          if (!stat || stat.size !== file.size || Math.floor(stat.mtimeMs) !== file.modified) { await abortFile(file, 'The source file changed or was deleted while sending.'); continue; }
          const { start, end } = chunkRange(file.size, index), buffer = Buffer.allocUnsafe(end - start);
          const { bytesRead } = await handle.read(buffer, 0, buffer.length, start);
          if (bytesRead !== buffer.length) { await abortFile(file, 'The source file got shorter while sending.'); continue; }
          try { await retry(() => request(address, 'PUT', `/v1/offers/${transfer.id}/files/${file.id}/chunks/${index}`, { ...expect, headers: { ...auth, 'x-deyli-sha256': sha(buffer), 'content-type': 'application/octet-stream' }, body: buffer, timeout: 120000 }), transfer, this.retryAttempts); } catch (error) { fatal ||= error; queue.length = 0; break; }
          file.sent.add(index); transfer.doneBytes += buffer.length; this.sample(transfer); this.touch();
        } finally { await handle?.close(); }
        try { await finish(file); } catch (error) { fatal ||= error; queue.length = 0; }
      }
    };
    await Promise.all(Array.from({ length: MAX_PARALLEL }, worker));
    if (fatal) throw fatal;
    if (transfer.cancelled) return;
    const failed = transfer.files.filter(file => file.state === 'error');
    this.setOut(transfer, { state: failed.length ? 'partial' : 'completed', error: failed.length ? `${failed.length} file${failed.length === 1 ? '' : 's'} stopped: ${failed[0].error}` : '' });
    this.toHistory(transfer);
  }

  sample(transfer) {
    const samples = (transfer.samples ||= []); samples.push([now(), transfer.doneBytes]);
    while (samples.length > 2 && now() - samples[0][0] > 4000) samples.shift();
  }

  // ---------- Pairing, history ----------
  pin(device, fingerprint) {
    if (!device.id) return;
    this.paired[device.id] = { id: device.id, name: device.name, emoji: device.emoji, fingerprint, pairedAt: this.paired[device.id]?.pairedAt || new Date().toISOString(), lastSeen: new Date().toISOString() };
    saveJson(this.dir, 'paired.json', this.paired);
  }
  forget(id) { for (const [fingerprint, entry] of this.verified) if (entry.id === id) this.verified.delete(fingerprint); delete this.paired[id]; saveJson(this.dir, 'paired.json', this.paired); this.touch(); }

  toHistory(item) {
    const entry = { id: `${item.id}-${now()}`, shareId: item.id, direction: item.direction, peer: item.direction === 'out' ? { name: item.device.name || item.device.address, emoji: item.device.emoji || '📡' } : { name: item.sender.name, emoji: item.sender.emoji }, state: item.state, error: item.error || '', files: item.files.length, bytes: item.totalBytes, at: new Date().toISOString(), names: item.files.slice(0, 5).map(file => file.path), kind: item.kind || 'files', ...(item.kind === 'text' && (item.direction === 'out' || item.state === 'completed') ? { text: item.text } : {}) };
    this.history = [entry, ...this.history].slice(0, 500); saveJson(this.dir, 'history.json', this.history);
  }
  clearHistory() { this.history = []; saveJson(this.dir, 'history.json', []); this.touch(); }

  // ---------- Discovery ----------
  startDiscovery() {
    this.stopDiscovery();
    if (!this.settings.discovery || this.status.peer !== 'listening') { this.status.discovery = 'off'; return; }
    try {
      this.bonjour = new Bonjour();
      this.bonjour.publish({ name: `${this.identity.name} ${this.identity.id.slice(0, 4)}`, type: SERVICE_TYPE, port: this.settings.peerPort, txt: { v: String(PROTOCOL_VERSION), id: this.identity.id, name: this.identity.name, emoji: this.identity.emoji, fp: this.identity.fingerprint, os: PLATFORM } });
      this.browser = this.bonjour.find({ type: SERVICE_TYPE });
      // mDNS data is untrusted: it only suggests an address; keys are checked over TLS and by the comparison code.
      this.browser.on('up', service => {
        const txt = service.txt || {}, id = String(txt.id || '').slice(0, 64);
        if (!id || id === this.identity.id) return;
        const v4 = (service.addresses || []).filter(address => /^\d+\.\d+\.\d+\.\d+$/.test(address));
        const ipv4 = v4.find(address => !address.startsWith('127.')) || v4[0] || service.referer?.address;
        if (!ipv4) return;
        this.discovered.set(id, { id, name: String(txt.name || service.name).slice(0, 60), emoji: String(txt.emoji || '📡').slice(0, 8), fingerprint: String(txt.fp || ''), address: `${ipv4}:${service.port}`, protocol: Number(txt.v) || 0, platform: normalizePlatform(txt.os), source: 'nearby', lastSeen: now() });
        this.touch();
      });
      this.browser.on('down', service => { const id = service.txt?.id; if (id && this.discovered.delete(id)) this.touch(); });
      this.status.discovery = 'on';
    } catch (error) { this.status.discovery = `error: ${error.message}`; }
  }
  async stop() {
    this.stopped = true; clearTimeout(this.relistenTimer); this.relistenTimer = null;
    clearInterval(this.timer); this.stopDiscovery(); this.client?.destroy();
    const server = this.server; this.server = null;
    if (server) await new Promise(resolve => { server.close(() => resolve()); server.closeAllConnections(); });
  }
  stopDiscovery() { try { this.browser?.stop(); this.bonjour?.unpublishAll(); this.bonjour?.destroy(); } catch { /* ignore */ } this.bonjour = null; this.browser = null; this.discovered.clear(); }

  async refreshManual() {
    await Promise.all(this.settings.manualDevices.map(async address => {
      try {
        const { data, fingerprint } = await this.client.request(address, 'GET', '/v1/info', { timeout: 4000 });
        this.manual.set(address, { id: data.id, name: data.name, emoji: data.emoji, fingerprint, protocol: data.protocol, platform: normalizePlatform(data.platform), address, online: true, lastSeen: now() });
      } catch (error) { this.manual.set(address, { ...(this.manual.get(address) || {}), address, online: false, error: error.message }); }
    }));
    this.touch();
  }
  async addManual(address) {
    const value = String(address || '').trim();
    if (!/^[\w.-]+(:\d{1,5})?$|^\[[0-9a-f:]+\](:\d{1,5})?$/i.test(value)) throw new Error('Enter an address like 192.168.1.20 or 192.168.1.20:53317.');
    const [host, port] = splitAddress(value), normalized = host.includes(':') ? `[${host}]:${port}` : `${host}:${port}`;
    if (!this.settings.manualDevices.includes(normalized)) this.updateSettings({ manualDevices: [...this.settings.manualDevices, normalized] });
    await this.refreshManual();
    const found = this.manual.get(normalized);
    if (!found?.online) throw new Error(`Saved, but ${normalized} is not answering: ${found?.error || 'unknown error'}`);
  }
  removeManual(address) { this.manual.delete(address); this.updateSettings({ manualDevices: this.settings.manualDevices.filter(item => item !== address) }); }

  devices() {
    const list = new Map();
    for (const device of this.manual.values()) list.set(device.id || `addr:${device.address}`, { ...device, key: device.id || `addr:${device.address}`, source: 'manual' });
    for (const device of this.discovered.values()) if (!list.has(device.id) || !list.get(device.id).online) list.set(device.id, { ...device, key: device.id, online: true, manualAddress: list.get(device.id)?.address });
    return [...list.values()].map(device => {
      const pinned = device.id && this.paired[device.id];
      return { ...device, paired: Boolean(pinned), keyChanged: Boolean(pinned && device.fingerprint && pinned.fingerprint !== normalizeFingerprint(device.fingerprint)), protocolMismatch: Boolean(device.protocol && device.protocol !== PROTOCOL_VERSION) };
    }).sort((a, b) => Number(b.online) - Number(a.online) || String(a.name).localeCompare(String(b.name)));
  }

  // ---------- Settings and housekeeping ----------
  updateSettings(patch) {
    const before = this.settings;
    const next = { ...before };
    if (patch.destination !== undefined) { const value = path.resolve(expandHome(patch.destination)); fs.mkdirSync(value, { recursive: true }); fs.accessSync(value, fs.constants.W_OK); next.destination = value; }
    if (patch.staging !== undefined) {
      const raw = String(patch.staging).trim();
      const value = raw ? path.resolve(expandHome(raw)) : '';
      if (value !== before.staging && [...this.incoming.values()].some(offer => offer.state === 'accepted')) throw new Error('Finish or cancel the files being received before changing the staging folder.');
      if (value) { fs.mkdirSync(value, { recursive: true }); fs.accessSync(value, fs.constants.W_OK); }
      next.staging = value;
    }
    if (patch.discovery !== undefined) next.discovery = Boolean(patch.discovery);
    if (patch.peerPort !== undefined) { const port = Number(patch.peerPort); if (!Number.isInteger(port) || port < 1024 || port > 65535) throw new Error('Port must be between 1024 and 65535.'); next.peerPort = port; }
    if (patch.manualDevices !== undefined) next.manualDevices = patch.manualDevices;
    if (patch.codeTimeout !== undefined) { if (!CODE_TIMEOUTS.includes(patch.codeTimeout)) throw new Error('Choose no timer, 2, 5 or 15 minutes for the code.'); next.codeTimeout = patch.codeTimeout; }
    this.settings = next; saveJson(this.dir, 'settings.json', next); this.touch();
    if (next.peerPort !== before.peerPort) void this.listen().then(() => this.startDiscovery());
    else if (next.discovery !== before.discovery) this.startDiscovery();
  }
  updateIdentity(patch) {
    if (patch.regenerate) Object.assign(this.identity, randomName());
    if (patch.name !== undefined) { const name = String(patch.name).trim().slice(0, 40); if (!name) throw new Error('Name cannot be empty.'); this.identity.name = name; }
    if (patch.emoji !== undefined) { const emoji = String(patch.emoji).trim(); if (!emoji || [...emoji].length > 4) throw new Error('Use one emoji.'); this.identity.emoji = emoji; }
    saveIdentity(this.dir, this.identity); this.touch(); this.startDiscovery();
  }

  tick() {
    for (const offer of this.incoming.values()) {
      this.expireIfDue(offer);
      if (!['verifying', 'awaiting-user', 'accepted'].includes(offer.state) && now() - offer.updatedAt > 30 * 60 * 1000) this.incoming.delete(offer.id);
    }
    for (const transfer of this.outgoing.values()) if (['completed', 'cancelled', 'rejected'].includes(transfer.state) && now() - transfer.updatedAt > 30 * 60 * 1000) this.outgoing.delete(transfer.id);
    if (this.settings.manualDevices.length) void this.refreshManual();
    // After sleep or a Wi-Fi change the mDNS sockets can be bound to an address that is gone: restart discovery when the addresses change.
    const addresses = localAddresses().join(',');
    if (this.lastAddresses !== undefined && addresses !== this.lastAddresses && this.status.peer === 'listening') this.startDiscovery();
    this.lastAddresses = addresses;
    if (this.status.peer !== 'listening' && !this.relistenTimer && !this.stopped) this.scheduleRelisten();
  }
  async expirePartials() {
    const root = this.stagingRoot();
    for (const name of await fsp.readdir(root).catch(() => [])) {
      const dir = path.join(root, name), stat = await fsp.stat(dir).catch(() => null);
      if (stat && now() - stat.mtimeMs > PARTIAL_TTL) await fsp.rm(dir, { recursive: true, force: true }).catch(() => {});
    }
  }

  async browse(target) {
    const dir = path.resolve(expandHome(target || os.homedir()));
    const entries = [];
    for (const dirent of await fsp.readdir(dir, { withFileTypes: true })) {
      if (dirent.name.startsWith('.') || dirent.isSymbolicLink() || WINDOWS_SYSTEM.test(dirent.name)) continue;
      const full = path.join(dir, dirent.name);
      if (dirent.isDirectory()) entries.push({ name: dirent.name, path: full, dir: true });
      else if (dirent.isFile()) { const stat = await fsp.stat(full).catch(() => null); if (stat) entries.push({ name: dirent.name, path: full, dir: false, size: stat.size }); }
    }
    entries.sort((a, b) => Number(b.dir) - Number(a.dir) || a.name.localeCompare(b.name));
    return { path: dir, parent: path.dirname(dir) === dir ? null : path.dirname(dir), home: os.homedir(), drives: windowsDrives(), entries: entries.slice(0, 2000) };
  }

  snapshot() {
    const speed = item => { const s = item.samples || []; if (s.length < 2 || now() - s.at(-1)[0] > 3000) return 0; const [t0, b0] = s[0], [t1, b1] = s.at(-1); return t1 > t0 ? Math.round((b1 - b0) / ((t1 - t0) / 1000)) : 0; };
    const out = [...this.outgoing.values()].map(item => ({ id: item.id, direction: 'out', kind: item.kind || 'files', text: item.kind === 'text' ? item.text : undefined, qr: item.state === 'awaiting-receiver' ? item.qr : undefined, peer: { name: item.device.name || item.device.address, emoji: item.device.emoji || '📡', address: item.device.address }, state: item.state, code: item.code, codeNeeded: item.codeNeeded !== false, error: item.error, totalBytes: item.totalBytes, doneBytes: item.doneBytes, speed: speed(item), createdAt: item.createdAt, updatedAt: item.updatedAt, files: item.files.slice(0, 200).map(file => ({ path: file.path, size: file.size, state: file.state, error: file.error })), fileCount: item.files.length }));
    const inc = [...this.incoming.values()].map(item => ({ id: item.id, direction: 'in', kind: item.kind || 'files', text: item.kind === 'text' && item.state === 'completed' ? item.text : undefined, textLength: item.kind === 'text' ? item.text.length : undefined, peer: { name: item.sender.name, emoji: item.sender.emoji, address: item.address, fingerprint: item.senderFingerprint, paired: Boolean(this.paired[item.sender.id]) }, state: item.state, codeWaivedUntil: item.state === 'awaiting-user' && item.codeWaivedUntil > now() ? item.codeWaivedUntil : 0, error: item.error, resume: item.resume, stalled: item.state === 'accepted' && now() - item.lastChunkAt > 60000, totalBytes: item.totalBytes, doneBytes: item.doneBytes, speed: speed(item), createdAt: item.createdAt, updatedAt: item.updatedAt, files: item.files.slice(0, 200).map(file => ({ path: file.path, size: file.size, state: file.state, error: file.error })), fileCount: item.files.length, freeBytes: freeSpace(this.settings.destination) }));
    return {
      version: this.version,
      me: { id: this.identity.id, name: this.identity.name, emoji: this.identity.emoji, fingerprint: this.identity.fingerprint, addresses: localAddresses(), port: this.settings.peerPort, platform: PLATFORM },
      status: this.status, settings: this.settings, devices: this.devices(), paired: Object.values(this.paired),
      transfers: [...inc, ...out].sort((a, b) => b.createdAt - a.createdAt), history: this.history, chunkSize: CHUNK_SIZE, protocol: PROTOCOL_VERSION,
    };
  }
}

async function retry(task, transfer, attempts = 6) {
  for (let attempt = 1; ; attempt++) {
    try { return await task(); } catch (error) {
      if (transfer.cancelled) throw error;
      if ([401, 403, 404, 410].includes(error.status)) throw error;
      if (attempt >= attempts) throw error;
      await sleep(Math.min(16000, 1000 * 2 ** attempt));
    }
  }
}
function doneBytesOf(file) { let total = 0; for (const index of file.chunks) { const { start, end } = chunkRange(file.size, index); total += end - start; } return total; }
async function uniquePath(target) {
  const { dir, name, ext } = path.parse(target);
  for (let i = 0; ; i++) { const candidate = i ? path.join(dir, `${name} (${i})${ext}`) : target; try { await fsp.access(candidate); } catch { return candidate; } }
}
function readJson(req) {
  return new Promise((resolve, reject) => {
    const chunks = []; let size = 0;
    req.on('data', chunk => { size += chunk.length; if (size > MAX_JSON) { reject(new HttpError(413, 'Request too large.')); req.destroy(); } else chunks.push(chunk); });
    req.on('end', () => { try { resolve(JSON.parse(Buffer.concat(chunks).toString('utf8') || '{}')); } catch { reject(new HttpError(400, 'Invalid JSON.')); } });
    req.on('error', reject);
  });
}
// Windows: system folders that are hidden in Explorer, and the drive letters that exist (C:\, D:\ …) for the folder picker.
const WINDOWS_SYSTEM = process.platform === 'win32' ? /^(\$.*|System Volume Information|desktop\.ini|thumbs\.db|ntuser\..*|NTUSER\..*)$/i : /^$/;
function windowsDrives() {
  if (process.platform !== 'win32') return [];
  return 'CDEFGHIJKLMNOPQRSTUVWXYZ'.split('').map(letter => `${letter}:\\`).filter(drive => { try { fs.accessSync(drive); return true; } catch { return false; } });
}
function freeSpace(dir) { try { const stats = fs.statfsSync(dir); return stats.bavail * stats.bsize; } catch { return null; } }
function localAddresses() { return Object.values(os.networkInterfaces()).flat().filter(item => item && item.family === 'IPv4' && !item.internal).map(item => item.address); }
export function formatBytes(bytes) { if (!bytes) return '0 B'; const units = ['B', 'KB', 'MB', 'GB', 'TB']; const i = Math.min(units.length - 1, Math.floor(Math.log(bytes) / Math.log(1024))); return `${(bytes / 1024 ** i).toFixed(i ? 1 : 0)} ${units[i]}`; }

/** One engine per process; kept on globalThis so Next's dev reloads and route bundles share it. */
export function getEngine() {
  globalThis.__deyliEngine ||= new Engine().start().catch(error => { globalThis.__deyliEngine = null; throw error; });
  return globalThis.__deyliEngine;
}
