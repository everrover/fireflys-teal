// fileER protocol v1 primitives. Pure functions; the spec is protocol/PROTOCOL.md and the shared
// vectors in protocol/vectors.json are checked by test/protocol.test.js and the iOS unit tests.
import { createHash, randomBytes } from 'node:crypto';

export const PROTOCOL_VERSION = 1;
export const CHUNK_SIZE = 8 * 1024 * 1024;
export const SERVICE_TYPE = 'deyli'; // mDNS _deyli._tcp
export const MAX_PARALLEL = 3;

const sha256 = (...parts) => { const hash = createHash('sha256'); for (const part of parts) hash.update(part); return hash.digest(); };
const hex = value => Buffer.isBuffer(value) ? value : Buffer.from(value, 'hex');

/** Lowercase hex SHA-256 of a DER certificate. Accepts Node's "AB:CD:…" fingerprint256 too. */
export const normalizeFingerprint = value => String(value || '').replace(/:/g, '').toLowerCase();
export const certFingerprint = der => sha256(der).toString('hex');
export const shortFingerprint = fp => normalizeFingerprint(fp).slice(0, 16).replace(/(.{4})(?!$)/g, '$1 ');

export const newSecret = () => randomBytes(32).toString('hex');
/** Step 1: the sender commits to its random number. */
export const commitment = secretHex => sha256(Buffer.from('deyli-commit-v1'), hex(secretHex)).toString('hex');
/** Step 4: both sides derive the 4-digit comparison code from both numbers and both certificate fingerprints. */
export function comparisonCode({ senderSecret, receiverSecret, senderFingerprint, receiverFingerprint }) {
  const digest = sha256(Buffer.from('deyli-code-v1'), hex(senderSecret), hex(receiverSecret), hex(normalizeFingerprint(senderFingerprint)), hex(normalizeFingerprint(receiverFingerprint)));
  return String(digest.readUInt32BE(0) % 10000).padStart(4, '0');
}

/** QR check: the same inputs as the code, full 256-bit strength. Shown as a QR on the sender, scanned by the receiver. */
export function qrProof({ senderSecret, receiverSecret, senderFingerprint, receiverFingerprint }) {
  return sha256(Buffer.from('deyli-qr-v1'), hex(senderSecret), hex(receiverSecret), hex(normalizeFingerprint(senderFingerprint)), hex(normalizeFingerprint(receiverFingerprint))).toString('hex');
}
/** Text inside the QR code: scheme, version, share id, proof. */
export const qrPayload = (shareId, proof) => `fileer-verify:1:${shareId}:${proof}`;
export function parseQrPayload(text) {
  const match = /^fileer-verify:1:([a-f0-9-]{16,64}):([a-f0-9]{64})$/i.exec(String(text || '').trim());
  return match ? { shareId: match[1].toLowerCase(), proof: match[2].toLowerCase() } : null;
}
/** Features this app supports, announced in GET /v1/info so senders know what an older peer cannot take. */
export const FEATURES = ['text', 'qr'];
export const MAX_TEXT = 64 * 1024; // characters in one text message

export const chunkCount = size => Math.ceil(size / CHUNK_SIZE);
export const chunkRange = (size, index) => { const start = index * CHUNK_SIZE; return { start, end: Math.min(size, start + CHUNK_SIZE) }; };
export const chunkHash = buffer => sha256(buffer).toString('hex');

const RESERVED = /^(con|prn|aux|nul|com\d|lpt\d)(\..*)?$/i;
/** Turns an offered relative path into safe path segments: no absolute paths, drive letters, "..", control or reserved names. */
export function safeSegments(relativePath) {
  const segments = String(relativePath || '').split(/[\\/]+/).map(part => part.replace(/[\u0000-\u001f\u007f<>:"|?*]/g, '').replace(/[. ]+$/g, '').trim())
    .filter(part => part && part !== '.' && part !== '..');
  const clean = segments.map(part => RESERVED.test(part) ? `_${part}` : part).map(part => part.slice(0, 200));
  return clean.length ? clean.slice(-16) : ['file'];
}

const ADJECTIVES = ['Amber', 'Brave', 'Calm', 'Clever', 'Cosy', 'Daring', 'Eager', 'Fancy', 'Gentle', 'Happy', 'Jolly', 'Kind', 'Lucky', 'Mellow', 'Nimble', 'Proud', 'Quick', 'Quiet', 'Rapid', 'Shiny', 'Snowy', 'Sunny', 'Swift', 'Tidy', 'Witty', 'Zesty'];
const ANIMALS = [['Otter', '🦦'], ['Fox', '🦊'], ['Panda', '🐼'], ['Koala', '🐨'], ['Tiger', '🐯'], ['Owl', '🦉'], ['Frog', '🐸'], ['Whale', '🐳'], ['Bee', '🐝'], ['Turtle', '🐢'], ['Parrot', '🦜'], ['Hedgehog', '🦔'], ['Penguin', '🐧'], ['Octopus', '🐙'], ['Lion', '🦁'], ['Rabbit', '🐰'], ['Dolphin', '🐬'], ['Badger', '🦡'], ['Flamingo', '🦩'], ['Unicorn', '🦄']];
/** A random two-word name and matching emoji. Names are labels, not identity. */
export function randomName() {
  const pick = list => list[randomBytes(2).readUInt16BE(0) % list.length];
  const [animal, emoji] = pick(ANIMALS);
  return { name: `${pick(ADJECTIVES)} ${animal}`, emoji };
}
