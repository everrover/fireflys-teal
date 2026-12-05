// fileER desktop app (Windows first; also runs on macOS and Linux). Electron shell around the existing React UI:
// it starts the Next.js server (UI + fileER engine) in a utility process on 127.0.0.1, shows it in a window,
// keeps receiving from the tray when the window is closed, and offers the system file dialogs to the UI.
const { app, BrowserWindow, Menu, Notification, Tray, dialog, ipcMain, nativeImage, shell, utilityProcess } = require('electron');
const fs = require('node:fs');
const fsp = require('node:fs/promises');
const net = require('node:net');
const path = require('node:path');

const APP_NAME = 'fileER';
const ROOT = path.join(__dirname, '..');
const ICON = path.join(__dirname, 'icon.png');
let win = null, tray = null, server = null, origin = '', quitting = false, toldAboutTray = false;
const seenOffers = new Set();

app.setName(APP_NAME);
if (process.platform === 'win32') app.setAppUserModelId('local.deyli.desktop');
if (!app.requestSingleInstanceLock()) app.quit();
app.on('second-instance', () => show());

const log = (...args) => console.log('[fileER]', ...args);

// First free port from 3003 on 127.0.0.1 (the UI port; the peer port 53317 is the engine's own setting).
function freePort(start = 3003) {
  return new Promise(resolve => {
    const probe = port => { const s = net.createServer(); s.once('error', () => probe(port + 1)); s.listen(port, '127.0.0.1', () => s.close(() => resolve(port))); };
    probe(start);
  });
}

// Packaged: the Next.js standalone server copied to resources/server. Unpacked (npm run desktop): next dev from the repo.
function serverCommand(port) {
  const packaged = path.join(process.resourcesPath || '', 'server', 'server.js');
  if (app.isPackaged) return { modulePath: packaged, args: [], cwd: path.dirname(packaged) };
  const standalone = path.join(ROOT, '.next', 'standalone', 'server.js');
  if (process.env.FILEER_STANDALONE_RUN && fs.existsSync(standalone)) return { modulePath: standalone, args: [], cwd: path.dirname(standalone) };
  return { modulePath: path.join(ROOT, 'node_modules', 'next', 'dist', 'bin', 'next'), args: ['dev', '--hostname', '127.0.0.1', '--port', String(port)], cwd: ROOT };
}

async function startServer() {
  const port = await freePort();
  const { modulePath, args, cwd } = serverCommand(port);
  const env = {
    ...process.env, PORT: String(port), HOSTNAME: '127.0.0.1', NODE_ENV: app.isPackaged || process.env.FILEER_STANDALONE_RUN ? 'production' : 'development',
    DEYLI_DATA_DIR: process.env.DEYLI_DATA_DIR || path.join(app.getPath('userData'), 'data'),
    NEXT_TELEMETRY_DISABLED: '1',
  };
  if (!app.isPackaged && !process.env.FILEER_STANDALONE_RUN) env.DEYLI_DIST_DIR ||= '.next-desktop'; // dev server next to `npm run dev`
  server = utilityProcess.fork(modulePath, args, { cwd, env, stdio: 'pipe', serviceName: 'fileER engine' });
  server.stdout?.on('data', data => process.stdout.write(data));
  server.stderr?.on('data', data => process.stderr.write(data));
  server.on('exit', code => { log('server exited', code); server = null; if (!quitting) { dialog.showErrorBox(APP_NAME, `The fileER engine stopped (code ${code}). The app will close.`); app.quit(); } });
  origin = `http://127.0.0.1:${port}`;
  for (const started = Date.now(); Date.now() - started < 120000;) {
    try { const response = await fetch(`${origin}/api/state`); if (response.ok) return; } catch { /* not up yet */ }
    await new Promise(resolve => setTimeout(resolve, 300));
  }
  throw new Error('The fileER engine did not start within 2 minutes.');
}

function createWindow() {
  win = new BrowserWindow({
    width: 1180, height: 780, minWidth: 380, minHeight: 520, show: false, title: APP_NAME, icon: ICON, backgroundColor: '#101317', autoHideMenuBar: true,
    webPreferences: { preload: path.join(__dirname, 'preload.cjs'), contextIsolation: true, sandbox: true, nodeIntegration: false, spellcheck: false },
  });
  win.removeMenu();
  // The local UI may use the camera, only to scan the sender's QR code. Every other permission is refused.
  const local = url => typeof url === 'string' && (url === origin || url.startsWith(`${origin}/`));
  win.webContents.session.setPermissionCheckHandler((contents, permission, requestingOrigin) => (permission === 'media' || permission === 'clipboard-sanitized-write') && local(requestingOrigin));
  win.webContents.session.setPermissionRequestHandler((contents, permission, callback, details) => {
    const cameraOnly = permission === 'media' && !(details.mediaTypes || []).includes('audio');
    callback(local(details.requestingUrl) && (cameraOnly || permission === 'clipboard-sanitized-write'));
  });
  // The window shows only the local UI; anything else opens in the default browser.
  win.webContents.setWindowOpenHandler(({ url }) => { if (/^https?:/.test(url)) void shell.openExternal(url); return { action: 'deny' }; });
  win.webContents.on('will-navigate', (event, url) => { if (!url.startsWith(origin)) { event.preventDefault(); if (/^https?:/.test(url)) void shell.openExternal(url); } });
  win.once('ready-to-show', () => win.show());
  win.on('close', event => {
    if (quitting) return;
    event.preventDefault(); win.hide();
    if (!toldAboutTray) { toldAboutTray = true; notify('fileER is still receiving', 'It keeps running in the tray. Right-click the tray icon to quit.'); }
  });
  void win.loadURL(origin);
}

function show() { if (!win) return; if (win.isMinimized()) win.restore(); win.show(); win.focus(); }
function notify(title, body) { if (!Notification.isSupported()) return; const n = new Notification({ title, body, icon: ICON }); n.on('click', show); n.show(); }

function createTray() {
  const image = nativeImage.createFromPath(ICON).resize({ width: 16, height: 16 });
  tray = new Tray(image);
  tray.setToolTip(APP_NAME);
  tray.setContextMenu(Menu.buildFromTemplate([
    { label: 'Open fileER', click: show },
    { label: 'Open received files', click: () => void openReceived() },
    { type: 'separator' },
    { label: 'Quit fileER', click: () => { quitting = true; app.quit(); } },
  ]));
  tray.on('click', show);
}

async function state() { const response = await fetch(`${origin}/api/state`); return response.json(); }
async function openReceived() { try { const { settings } = await state(); await fsp.mkdir(settings.destination, { recursive: true }); await shell.openPath(settings.destination); } catch (error) { log(error.message); } }

// Incoming shares need the user: raise a system notification when one arrives and the window is not in front.
async function watchOffers() {
  try {
    const { transfers } = await state();
    for (const item of transfers) {
      if (item.direction !== 'in' || item.state !== 'awaiting-user' || seenOffers.has(item.id)) continue;
      seenOffers.add(item.id);
      if (win?.isFocused()) continue;
      if (item.kind === 'text') notify(`${item.peer.emoji} ${item.peer.name} wants to send a message`, 'Open fileER and type the code shown on the other device, or scan its QR code. The message is shown after you accept.');
      else notify(`${item.peer.emoji} ${item.peer.name} wants to send files`, `${item.fileCount} file${item.fileCount === 1 ? '' : 's'}. Open fileER and type the code shown on the other device, or scan its QR code.`);
      win?.flashFrame(true);
    }
  } catch { /* engine busy or restarting */ }
  setTimeout(watchOffers, 1500);
}

// System dialogs for the send picker. Only the local UI may ask; the answer is the chosen paths with sizes.
ipcMain.handle('fileer:pick', async (event, { folders } = {}) => {
  if (!event.senderFrame?.url.startsWith(origin)) throw new Error('Not allowed.');
  const result = await dialog.showOpenDialog(win, { title: folders ? 'Choose folders to send' : 'Choose files to send', properties: folders ? ['openDirectory', 'multiSelections'] : ['openFile', 'multiSelections'] });
  if (result.canceled) return [];
  return Promise.all(result.filePaths.map(async file => { const stat = await fsp.stat(file); return { path: file, name: path.basename(file) || file, dir: stat.isDirectory(), size: stat.isDirectory() ? 0 : stat.size }; }));
});
ipcMain.handle('fileer:open-received', event => { if (event.senderFrame?.url.startsWith(origin)) return openReceived(); });

app.on('before-quit', () => { quitting = true; });
app.on('will-quit', () => { server?.kill(); });
app.on('window-all-closed', () => { /* stay in the tray */ });
app.on('activate', show);

app.whenReady().then(async () => {
  try {
    await startServer();
    createWindow();
    createTray();
    void watchOffers();
  } catch (error) {
    dialog.showErrorBox(APP_NAME, `fileER could not start.\n\n${error.message}`);
    quitting = true; app.quit();
  }
});
