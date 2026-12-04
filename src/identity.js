// Device identity: a stable random id, a P-256 key with a self-signed certificate (fingerprint = SHA-256 of DER),
// and a random two-word name and emoji that installed apps keep until the user changes it.
import { X509Certificate, randomUUID } from 'node:crypto';
import selfsigned from 'selfsigned';
import { loadJson, saveJson } from './store.js';
import { certFingerprint, randomName } from './protocol.js';

export async function loadIdentity(dir) {
  let identity = loadJson(dir, 'identity.json', null);
  if (!identity?.key || !identity?.cert) {
    const notAfterDate = new Date(Date.now() + 20 * 365 * 864e5);
    const pems = await selfsigned.generate([{ name: 'commonName', value: 'deyli' }], { keyType: 'ec', curve: 'P-256', algorithm: 'sha256', notAfterDate });
    identity = { id: randomUUID(), ...randomName(), key: pems.private, cert: pems.cert, createdAt: new Date().toISOString() };
    saveJson(dir, 'identity.json', identity);
  }
  identity.fingerprint = certFingerprint(new X509Certificate(identity.cert).raw);
  return identity;
}
export function saveIdentity(dir, identity) {
  const { fingerprint, ...stored } = identity; // eslint-disable-line no-unused-vars
  saveJson(dir, 'identity.json', stored);
}
