export const MAX_MULTIPART_PARTS = 10000;
export function nowIso() { return new Date().toISOString(); }
export function httpError(status, code, message) { return Object.assign(new Error(message), { status, code }); }
export function parsePositiveInt(value, fallback = null) { const parsed = Number(value); return !Number.isFinite(parsed) || parsed < 0 ? fallback : Math.floor(parsed); }
export function isGenericMimeType(mimeType) { return mimeType === 'application/octet-stream' || mimeType === 'binary/octet-stream'; }
