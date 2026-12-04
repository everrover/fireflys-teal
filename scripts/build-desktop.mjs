// Builds the desktop app: Next.js standalone server (UI + engine), then the Electron installer.
//   node scripts/build-desktop.mjs            -> release/fileER Setup <version>.exe on Windows (dmg / AppImage elsewhere)
//   node scripts/build-desktop.mjs --dir      -> unpacked app only, in release/win-unpacked (quick check)
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';

const root = path.resolve(import.meta.dirname, '..');
const bin = name => path.join(root, 'node_modules', '.bin', process.platform === 'win32' ? `${name}.cmd` : name);
const run = (command, args, env = {}) => {
  const result = spawnSync(bin(command), args, { cwd: root, stdio: 'inherit', shell: process.platform === 'win32', env: { ...process.env, ...env } });
  if (result.status !== 0) process.exit(result.status ?? 1);
};

fs.rmSync(path.join(root, '.next', 'standalone'), { recursive: true, force: true });
run('next', ['build'], { FILEER_STANDALONE: '1', DEYLI_DIST_DIR: '.next', NEXT_TELEMETRY_DISABLED: '1' });

// The standalone server serves public/ and .next/static only when they are copied next to it.
const standalone = path.join(root, '.next', 'standalone');
fs.cpSync(path.join(root, 'public'), path.join(standalone, 'public'), { recursive: true });
fs.cpSync(path.join(root, '.next', 'static'), path.join(standalone, '.next', 'static'), { recursive: true });
// The tracer copies the whole repo (src/store.js resolves paths from process.cwd()); the server needs only these.
// This also keeps runtime state (data/, .env) out of the app.
const KEEP = new Set(['server.js', 'package.json', '.next', 'node_modules', 'public']);
for (const name of fs.readdirSync(standalone)) if (!KEEP.has(name)) fs.rmSync(path.join(standalone, name), { recursive: true, force: true });

run('electron-builder', [...process.argv.slice(2)]);
