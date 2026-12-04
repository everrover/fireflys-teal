export async function api(url, { method = 'GET', body } = {}) {
  const response = await fetch(url, { method, headers: body ? { 'content-type': 'application/json' } : {}, body: body ? JSON.stringify(body) : undefined, cache: 'no-store' });
  const data = await response.json().catch(() => ({}));
  if (!response.ok) throw new Error(data.error || `Request failed (${response.status})`);
  return data;
}
export function formatBytes(bytes) {
  if (bytes === null || bytes === undefined) return '—';
  if (!bytes) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'], i = Math.min(units.length - 1, Math.floor(Math.log(bytes) / Math.log(1024)));
  return `${(bytes / 1024 ** i).toFixed(i ? 1 : 0)} ${units[i]}`;
}
export function formatDuration(seconds) {
  if (!Number.isFinite(seconds) || seconds <= 0) return '';
  if (seconds < 60) return `${Math.ceil(seconds)} s`;
  if (seconds < 3600) return `${Math.floor(seconds / 60)} min ${Math.round(seconds % 60)} s`;
  return `${Math.floor(seconds / 3600)} h ${Math.round((seconds % 3600) / 60)} min`;
}
export const shortFingerprint = fp => String(fp || '').slice(0, 16).replace(/(.{4})(?!$)/g, '$1 ');
export const STATE_LABEL = {
  connecting: 'Connecting', 'awaiting-receiver': 'Waiting for receiver', sending: 'Sending', interrupted: 'Interrupted', completed: 'Completed', partial: 'Partly sent',
  failed: 'Failed', rejected: 'Declined', cancelled: 'Cancelled', verifying: 'Verifying', 'awaiting-user': 'Needs your answer', accepted: 'Receiving', expired: 'Expired',
};
export const stateTone = state => ['completed'].includes(state) ? 'ok' : ['failed', 'rejected', 'cancelled', 'expired', 'partial', 'interrupted'].includes(state) ? 'danger' : 'accent';
// Device type from /v1/info `platform` or the TXT key `os`.
export const DEVICE_KIND = { ios: ['📱', 'iPhone'], ipados: ['📱', 'iPad'], android: ['📱', 'Android'], macos: ['💻', 'Mac'], windows: ['🖥', 'Windows PC'], linux: ['🖥', 'Linux'] };
