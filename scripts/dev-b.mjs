// Second desktop instance for testing on one machine (UI on 3004, peer port 53318, own data in data-b/).
// A Node launcher instead of `VAR=value next dev`, so it also runs in PowerShell and cmd.
import { spawn } from 'node:child_process';
import path from 'node:path';

const root = path.resolve(import.meta.dirname, '..');
const next = path.join(root, 'node_modules', 'next', 'dist', 'bin', 'next');
const child = spawn(process.execPath, [next, 'dev', '--hostname', '127.0.0.1', '--port', '3004'], {
  cwd: root, stdio: 'inherit',
  env: { ...process.env, DEYLI_DIST_DIR: '.next-b', DEYLI_DATA_DIR: './data-b', DEYLI_PEER_PORT: '53318', DEYLI_DESTINATION: './data-b/received' },
});
child.on('exit', code => process.exit(code ?? 0));
for (const signal of ['SIGINT', 'SIGTERM']) process.on(signal, () => child.kill(signal));
