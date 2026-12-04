import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { chunkCount, chunkRange, commitment, comparisonCode, parseQrPayload, qrPayload, qrProof, safeSegments, CHUNK_SIZE } from '../src/protocol.js';

const vectors = JSON.parse(readFileSync(new URL('../protocol/vectors.json', import.meta.url), 'utf8'));

test('chunk size matches the shared vectors', () => assert.equal(CHUNK_SIZE, vectors.chunkSize));
test('commitments and comparison codes match the shared vectors', () => {
  for (const item of vectors.code) {
    assert.equal(commitment(item.senderSecret), item.commitment);
    assert.equal(comparisonCode(item), item.code);
    assert.equal(qrProof(item), item.qrProof);
    assert.deepEqual(parseQrPayload(qrPayload('0123456789abcdef', item.qrProof)), { shareId: '0123456789abcdef', proof: item.qrProof });
  }
});
test('code changes when any fingerprint changes', () => {
  const item = vectors.code[0];
  assert.notEqual(comparisonCode({ ...item, receiverFingerprint: 'cc'.repeat(32) }), item.code);
});
test('offered paths are sanitised', () => { for (const item of vectors.paths) assert.deepEqual(safeSegments(item.input), item.segments); });
test('chunk ranges cover the file exactly', () => {
  const size = CHUNK_SIZE * 2 + 5;
  assert.equal(chunkCount(size), 3); assert.equal(chunkCount(0), 0);
  assert.deepEqual(chunkRange(size, 2), { start: CHUNK_SIZE * 2, end: size });
});
