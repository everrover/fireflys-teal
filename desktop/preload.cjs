// Exposes the two desktop-only helpers to the React UI as window.fileer. Nothing else from Node or Electron reaches the page.
const { contextBridge, ipcRenderer } = require('electron');

contextBridge.exposeInMainWorld('fileer', {
  desktop: true,
  pick: options => ipcRenderer.invoke('fileer:pick', { folders: Boolean(options?.folders) }),
  openReceived: () => ipcRenderer.invoke('fileer:open-received'),
});
