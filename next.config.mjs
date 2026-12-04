export default {
  devIndicators: false,
  poweredByHeader: false,
  distDir: process.env.DEYLI_DIST_DIR || '.next',
  serverExternalPackages: ['selfsigned', 'bonjour-service'],
  turbopack: { root: process.cwd() },
  outputFileTracingRoot: process.cwd(),
};
