// Device types: what this desktop reports, and how values from other apps (TXT `os`, /v1/info `platform`) are read.
import test from 'node:test';
import assert from 'node:assert/strict';
import { PLATFORM, normalizePlatform } from '../src/engine.js';

test('this desktop reports windows, macos or linux, never the raw Node name', () => {
  assert.ok(['windows', 'macos', 'linux'].includes(PLATFORM));
  if (process.platform === 'win32') assert.equal(PLATFORM, 'windows');
});

test('device types from other apps are normalised', () => {
  assert.equal(normalizePlatform('win32'), 'windows');
  assert.equal(normalizePlatform('darwin'), 'macos');
  assert.equal(normalizePlatform('Android'), 'android');
  assert.equal(normalizePlatform('ipados'), 'ipados');
  assert.equal(normalizePlatform('freebsd'), 'linux');
  assert.equal(normalizePlatform(undefined), '');
});
