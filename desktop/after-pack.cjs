// electron-builder hook: copies the Next.js standalone server (with its node_modules, which extraResources would drop)
// into the packaged app's resources/server, where desktop/main.cjs starts it.
const fs = require('node:fs');
const path = require('node:path');

exports.default = async function afterPack(context) {
  const { appOutDir, electronPlatformName, packager } = context;
  const resources = electronPlatformName === 'darwin' ? path.join(appOutDir, `${packager.appInfo.productFilename}.app`, 'Contents', 'Resources') : path.join(appOutDir, 'resources');
  const from = path.join(packager.projectDir, '.next', 'standalone');
  if (!fs.existsSync(path.join(from, 'server.js'))) throw new Error('Run the Next.js standalone build first: npm run desktop:build');
  fs.cpSync(from, path.join(resources, 'server'), { recursive: true, dereference: true });
};
