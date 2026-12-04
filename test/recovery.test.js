// The peer server comes back by itself after it could not open its port, and on Retry.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import { Engine } from '../src/engine.js';

test('a blocked port is retried until it is free', async () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'deyli-recovery-'));
  const port = 40000 + Math.floor(Math.random() * 20000);
  const blocker = net.createServer();
  await new Promise(resolve => blocker.listen(port, '0.0.0.0', resolve));
  const engine = await new Engine({ dir: path.join(root, 'data'), settings: { peerPort: port, discovery: false, destination: path.join(root, 'received'), manualDevices: [] } }).start();
  try {
    assert.equal(engine.status.peer, 'error');
    assert.ok(engine.status.retryAt > Date.now(), 'a retry is scheduled');
    await engine.retryNetworking();
    assert.equal(engine.status.peer, 'error', 'Retry while still blocked keeps the error');
    await new Promise(resolve => blocker.close(resolve));
    const end = Date.now() + 10000;
    while (engine.status.peer !== 'listening' && Date.now() < end) await new Promise(resolve => setTimeout(resolve, 100));
    assert.equal(engine.status.peer, 'listening', 'recovered without a restart');
  } finally { await engine.stop(); blocker.close(); fs.rmSync(root, { recursive: true, force: true }); }
});
