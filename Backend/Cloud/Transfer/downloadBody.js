// Downstream cancellation propagates through the reader to R2. A dead isolate's rows expire in SQLite/D1.
export function limitBody(response, lease, waitUntil) {
    const reader = response.body.getReader();
    let releasing;
    const release = () => releasing ??= lease.release();
    const stream = new ReadableStream({
        async pull(controller) {
            try {
                const {value, done} = await reader.read();
                if (done) { await release(); controller.close(); return; }
                await lease.heartbeat();
                controller.enqueue(value);
            } catch (error) {
                try { await reader.cancel(error); } finally { await release(); }
                controller.error(error);
            }
        },
        async cancel(reason) {
            try { await reader.cancel(reason); } finally { await release(); }
        }
    }, {highWaterMark: 0});
    const headers = new Headers(response.headers);
    // workerd computes Content-Length from fixed-length streams, even when the HTTP header is set.
    const fixed = new FixedLengthStream(Number(headers.get('Content-Length')));
    waitUntil(stream.pipeTo(fixed.writable).catch(() => {}));
    return new Response(fixed.readable, {status: response.status, headers});
}
