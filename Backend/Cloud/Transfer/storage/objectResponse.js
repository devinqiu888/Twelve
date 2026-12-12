function responseRange(range, objectSize) {
    if (!range) return null;

    if (range.offset !== undefined) {
        const start = range.offset;
        const length = range.length ?? Math.max(objectSize - start, 0);
        return {
            start,
            end: start + length - 1,
            length
        };
    }

    if (range.suffix !== undefined) {
        const length = Math.min(range.suffix, objectSize);
        return {
            start: objectSize - length,
            end: objectSize - 1,
            length
        };
    }

    return null;
}

export function objectResponse(object, range = null, downloadName = null) {
    const headers = new Headers();
    object.writeHttpMetadata(headers);
    headers.set('Accept-Ranges', 'bytes');
    headers.set('X-Content-Type-Options', 'nosniff');
    headers.set('Cache-Control', 'private, no-store');
    headers.set('ETag', object.httpEtag);

    if (downloadName) {
        headers.set('Content-Disposition', `attachment; filename="${downloadName.replaceAll('"', '')}"`);
    }

    const resolvedRange = responseRange(range, object.size);
    if (resolvedRange) {
        headers.set('Content-Range', `bytes ${resolvedRange.start}-${resolvedRange.end}/${object.size}`);
        headers.set('Content-Length', String(resolvedRange.length));
        return new Response(object.body, { status: 206, headers });
    } else {
        headers.set('Content-Length', String(object.size));
    }

    return new Response(object.body, { status: 200, headers });
}
