export async function putObject(bucket, key, body, mimeType, metadata = {}) {
    await bucket.put(key, body, {
        httpMetadata: {
            contentType: mimeType || 'application/octet-stream'
        },
        customMetadata: metadata
    });
}
