// A missing header requests the entire object. False denotes a range we cannot serve.
export function parseRangeHeader(header, size) {
    if (!header) return null;
    const match = /^bytes=(\d*)-(\d*)$/.exec(header);
    if (!match || (!match[1] && !match[2]) || size === 0) return false;
    const start = match[1] ? Number(match[1]) : Math.max(0, size - Number(match[2]));
    const end = match[1] && match[2] ? Math.min(Number(match[2]), size - 1) : size - 1;
    return Number.isSafeInteger(start) && start <= end ? {start, end} : false;
}
