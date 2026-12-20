// Small JSON store in the data folder (DEYLI_DATA_DIR, default ./data). Writes are atomic (temp file + rename).
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';

export const dataDir = () => path.resolve(process.env.DEYLI_DATA_DIR || path.join(process.cwd(), 'data'));

export function loadJson(dir, name, fallback) {
  try { return JSON.parse(fs.readFileSync(path.join(dir, name), 'utf8')); } catch { return fallback; }
}
export function saveJson(dir, name, value) {
  fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
  const file = path.join(dir, name), temp = `${file}.${process.pid}.tmp`;
  fs.writeFileSync(temp, JSON.stringify(value, null, 2), { mode: 0o600 });
  fs.renameSync(temp, file);
}

/** Choices for how long a share's 4-digit code stays valid, in minutes. 0 = no timer. */
export const CODE_TIMEOUTS = [0, 2, 5, 15];

export const defaultSettings = () => ({
  destination: process.env.DEYLI_DESTINATION || path.join(os.homedir(), 'Downloads', 'fileER'),
  discovery: process.env.DEYLI_DISCOVERY !== '0',
  peerPort: Number(process.env.DEYLI_PEER_PORT) || 53317,
  // Folder for partial files while receiving; '' = inside the destination. fileER always works in its own .deyli-staging subfolder.
  staging: process.env.DEYLI_STAGING || '',
  verification: 'code',
  codeTimeout: 5,
  guests: false,
  manualDevices: [],
});
