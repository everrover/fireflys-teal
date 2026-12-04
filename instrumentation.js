// Starts the peer server and discovery when the Next server boots, not on the first page load.
export async function register() {
  if (process.env.NEXT_RUNTIME !== 'nodejs') return;
  const { getEngine } = await import('./src/engine.js');
  await getEngine().catch(error => console.error('[deyli] engine failed to start:', error));
}
