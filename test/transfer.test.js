// End to end: two engines on 127.0.0.1 with mutual TLS, comparison code, chunked transfer, wrong code, drop and resume.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createHash, randomBytes } from 'node:crypto';
import { Engine } from '../src/engine.js';

const root = fs.mkdtempSync(path.join(os.tmpdir(), 'deyli-test-'));
const port = 40000 + Math.floor(Math.random() * 20000);
const make = (name, peerPort) => new Engine({ dir: path.join(root, name, 'data'), settings: { peerPort, discovery: false, destination: path.join(root, name, 'received'), manualDevices: [] }, retryAttempts: 2 }).start();
const hashFile = file => createHash('sha256').update(fs.readFileSync(file)).digest('hex');
const waitFor = async (check, label, ms = 30000) => { const end = Date.now() + ms; for (;;) { const value = check(); if (value) return value; if (Date.now() > end) throw new Error(`Timed out: ${label}`); await new Promise(resolve => setTimeout(resolve, 50)); } };

const source = path.join(root, 'source', 'Album');
fs.mkdirSync(path.join(source, 'nested'), { recursive: true });
fs.writeFileSync(path.join(source, 'big.bin'), randomBytes(20 * 1024 * 1024 + 123));
fs.writeFileSync(path.join(source, 'empty.txt'), '');
fs.writeFileSync(path.join(source, 'nested', 'note.txt'), 'hello from deyli');

let a, b, deviceKey;
test.before(async () => { a = await make('a', port); b = await make('b', port + 1); await a.addManual(`127.0.0.1:${port + 1}`); deviceKey = a.devices()[0].key; });
test.after(async () => { await a?.stop(); await b?.stop(); fs.rmSync(root, { recursive: true, force: true }); });

async function offer(paths) {
  const id = await a.send(deviceKey, paths);
  const transfer = a.outgoing.get(id);
  await waitFor(() => transfer.state === 'awaiting-receiver' && b.incoming.get(id)?.state === 'awaiting-user', 'offer');
  return { id, transfer };
}

test('a folder arrives intact after the code check', async () => {
  const { id, transfer } = await offer([source]);
  assert.match(transfer.code, /^\d{4}$/);
  assert.equal(b.incoming.get(id).code, transfer.code, 'both sides derive the same code');
  await b.acceptOffer(id, transfer.code);
  await waitFor(() => transfer.state === 'completed', 'completed');
  const received = path.join(root, 'b', 'received', 'Album');
  assert.equal(hashFile(path.join(received, 'big.bin')), hashFile(path.join(source, 'big.bin')));
  assert.equal(fs.readFileSync(path.join(received, 'nested', 'note.txt'), 'utf8'), 'hello from deyli');
  assert.equal(fs.statSync(path.join(received, 'empty.txt')).size, 0);
  assert.equal(b.incoming.get(id).state, 'completed');
  assert.ok(a.paired[b.identity.id] && b.paired[a.identity.id], 'both sides pinned each other');
  assert.equal(fs.existsSync(path.join(root, 'b', 'received', '.deyli-staging', id)), false, 'staging cleaned');
});

test('sending again never overwrites', async () => {
  const { id, transfer } = await offer([path.join(source, 'nested', 'note.txt')]);
  await b.acceptOffer(id, transfer.code);
  await waitFor(() => transfer.state === 'completed', 'completed');
  assert.ok(fs.existsSync(path.join(root, 'b', 'received', 'note.txt')));
  const { id: id2, transfer: t2 } = await offer([path.join(source, 'nested', 'note.txt')]);
  await b.acceptOffer(id2, t2.code);
  await waitFor(() => t2.state === 'completed', 'completed');
  assert.ok(fs.existsSync(path.join(root, 'b', 'received', 'note (1).txt')));
});

test('a custom staging folder is used, then the files move into the destination', async () => {
  const staging = path.join(root, 'b-staging');
  b.updateSettings({ staging });
  try {
    const big = path.join(source, 'big.bin');
    const { id, transfer } = await offer([big]);
    await b.acceptOffer(id, transfer.code);
    assert.ok(fs.existsSync(path.join(staging, '.deyli-staging', id)), 'partials go to the chosen folder');
    await waitFor(() => transfer.state === 'completed', 'completed');
    const arrived = b.incoming.get(id).files[0].finalPath;
    assert.equal(path.dirname(arrived), path.join(root, 'b', 'received'));
    assert.equal(hashFile(arrived), hashFile(big));
    assert.equal(fs.existsSync(path.join(staging, '.deyli-staging', id)), false, 'staging cleaned');
  } finally { b.updateSettings({ staging: '' }); }
  assert.equal(b.settings.staging, '', 'empty means the default again');
});

test('within 5 minutes of a typed code, the same device needs only an accept', async () => {
  const note = path.join(source, 'nested', 'note.txt');
  const first = await offer([note]);
  await b.acceptOffer(first.id, first.transfer.code);
  await waitFor(() => first.transfer.state === 'completed', 'completed');
  const second = await offer([note]);
  assert.equal(second.transfer.codeNeeded, false, 'the sender is told no code is needed');
  assert.ok(b.incoming.get(second.id).codeWaivedUntil > Date.now());
  await b.acceptOffer(second.id, '');
  await waitFor(() => second.transfer.state === 'completed', 'completed without a code');
  // Once the window is over, the code is asked again.
  b.verified.get(a.identity.fingerprint).at -= 5 * 60 * 1000 + 1;
  const third = await offer([note]);
  assert.equal(third.transfer.codeNeeded, true);
  await assert.rejects(b.acceptOffer(third.id, ''), /did not match/);
  await waitFor(() => third.transfer.state === 'failed', 'sender sees failure');
  b.failures.clear();
});

test('a text message arrives after the code check and only then is shown', async () => {
  const message = 'Wi-Fi password is on the fridge 🧊\nsecond line';
  const id = await a.sendText(deviceKey, message);
  const transfer = a.outgoing.get(id);
  await waitFor(() => transfer.state === 'awaiting-receiver' && b.incoming.get(id)?.state === 'awaiting-user', 'text offer');
  const before = b.snapshot().transfers.find(item => item.id === id);
  assert.equal(before.kind, 'text');
  assert.equal(before.text, undefined, 'not shown before accepting');
  assert.equal(before.textLength, message.length);
  await b.acceptOffer(id, transfer.code);
  await waitFor(() => transfer.state === 'completed', 'sender sees it delivered');
  assert.equal(b.snapshot().transfers.find(item => item.id === id).text, message);
  assert.equal(b.history[0].text, message, 'kept in history on the receiver');
  assert.equal(fs.existsSync(path.join(root, 'b', 'received', '.deyli-staging', id)), false, 'nothing staged for text');
});

test('scanning the sender QR code accepts; a QR for another share is refused without stopping it', async () => {
  b.verified.clear();
  const first = await offer([path.join(source, 'nested', 'note.txt')]);
  const second = await offer([path.join(source, 'nested', 'note.txt')]);
  assert.match(first.transfer.qr, /^fileer-verify:1:/);
  await assert.rejects(b.acceptOffer(first.id, '', second.transfer.qr), /another share/);
  assert.equal(b.incoming.get(first.id).state, 'awaiting-user', 'still waiting');
  await assert.rejects(b.acceptOffer(first.id, '', 'hello'), /not a fileER QR/);
  await b.acceptOffer(first.id, '', first.transfer.qr);
  await waitFor(() => first.transfer.state === 'completed', 'completed via QR');
  const forged = second.transfer.qr.replace(/[0-9a-f]{64}$/, '0'.repeat(64));
  await assert.rejects(b.acceptOffer(second.id, '', forged), /QR code did not match/);
  await waitFor(() => second.transfer.state === 'failed', 'sender sees failure');
  b.failures.clear(); b.verified.clear();
});

test('the code expires after the receiver\u2019s timer, without counting as a failed check', async () => {
  b.verified.clear();
  assert.equal(b.settings.codeTimeout, 5, '5 minutes by default');
  const note = path.join(source, 'nested', 'note.txt');
  const { id, transfer } = await offer([note]);
  const incoming = b.incoming.get(id);
  assert.ok(Math.abs(incoming.codeExpiresAt - Date.now() - 5 * 60 * 1000) < 5000);
  incoming.codeExpiresAt = Date.now() - 1;
  await assert.rejects(b.acceptOffer(id, transfer.code), /code expired/);
  assert.equal(incoming.state, 'expired');
  await waitFor(() => transfer.state === 'failed', 'sender stops');
  assert.match(transfer.error, /code expired/);
  assert.equal(b.failures.size, 0);
});

test('the code timer can be changed or turned off', async () => {
  b.verified.clear();
  assert.throws(() => b.updateSettings({ codeTimeout: 3 }), /Choose/);
  const note = path.join(source, 'nested', 'note.txt');
  try {
    for (const minutes of [2, 15, 0]) {
      b.updateSettings({ codeTimeout: minutes });
      const { id } = await offer([note]);
      const incoming = b.incoming.get(id);
      if (!minutes) {
        assert.equal(incoming.codeExpiresAt, 0);
        incoming.createdAt -= 24 * 3600 * 1000;
        b.tick();
        assert.equal(incoming.state, 'awaiting-user', 'no timer: still waiting a day later');
      } else assert.ok(Math.abs(incoming.codeExpiresAt - Date.now() - minutes * 60 * 1000) < 5000);
      await a.cancel(id);
      await b.rejectOffer(id);
    }
  } finally { b.updateSettings({ codeTimeout: 5 }); }
});

test('a wrong code stops the share on both sides', async () => {
  const { id, transfer } = await offer([path.join(source, 'nested', 'note.txt')]);
  const wrong = String((Number(transfer.code) + 1) % 10000).padStart(4, '0');
  await assert.rejects(b.acceptOffer(id, wrong), /did not match/);
  await waitFor(() => transfer.state === 'failed', 'sender sees failure');
  assert.match(transfer.error, /did not match/);
});

test('a dropped connection resumes with only the missing chunks', async () => {
  const file = path.join(root, 'source', 'movie.bin');
  fs.writeFileSync(file, randomBytes(64 * 1024 * 1024));
  const { id, transfer } = await offer([file]);
  await b.acceptOffer(id, transfer.code);
  await waitFor(() => b.incoming.get(id).doneBytes >= 16 * 1024 * 1024, 'some chunks');
  await b.stop(); // network drop
  await waitFor(() => transfer.state === 'interrupted', 'interrupted', 60000);
  const kept = b.incoming.get(id).files[0].chunks.size;
  await b.listen();
  await a.resume(id);
  await waitFor(() => b.incoming.get(id)?.state === 'awaiting-user', 'resume offer');
  assert.equal(b.incoming.get(id).resume, true);
  assert.ok(b.incoming.get(id).files[0].chunks.size >= kept - 1, 'verified chunks were kept');
  await b.acceptOffer(id, transfer.code);
  await waitFor(() => transfer.state === 'completed', 'completed after resume', 60000);
  assert.equal(hashFile(path.join(root, 'b', 'received', 'movie.bin')), hashFile(file));
});

test('a changed key for a paired device is blocked', async () => {
  b.paired[a.identity.id].fingerprint = 'ff'.repeat(32);
  const id = await a.send(deviceKey, [path.join(source, 'nested', 'note.txt')]);
  const transfer = a.outgoing.get(id);
  await waitFor(() => transfer.state === 'failed', 'blocked');
  assert.match(transfer.error, /different key/);
});
