export default {
  devIndicators: false,
  poweredByHeader: false,
  distDir: process.env.DEYLI_DIST_DIR || '.next',
  // The desktop app (scripts/build-desktop.mjs) ships the self-contained server in .next/standalone.
  ...(process.env.FILEER_STANDALONE ? { output: 'standalone' } : {}),
  serverExternalPackages: ['selfsigned', 'bonjour-service'],
  turbopack: { root: process.cwd() },
  outputFileTracingRoot: process.cwd(),
};
