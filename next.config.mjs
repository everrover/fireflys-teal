export default {
  devIndicators: false,
  poweredByHeader: false,
  distDir: process.env.DEYLI_DIST_DIR || '.next',
  // The desktop app (scripts/build-desktop.mjs) ships the self-contained server in .next/standalone.
  ...(process.env.FILEER_STANDALONE ? { output: 'standalone' } : {}),
  serverExternalPackages: ['selfsigned', 'bonjour-service'],
  turbopack: { root: process.cwd() },
  outputFileTracingRoot: process.cwd(),
  // src/store.js resolves paths from process.cwd(), so the tracer would copy the whole repo into .next/standalone.
  // Leave out the native apps, build outputs and runtime data (a Gradle build running at the same time broke the copy).
  outputFileTracingExcludes: {
    '/*': ['android/**/*', 'ios/**/*', 'release/**/*', 'desktop/**/*', 'data/**/*', 'data-*/**/*', '.next-*/**/*', 'test/**/*', '*.md', '.git/**/*', '.claude/**/*'],
  },
};
