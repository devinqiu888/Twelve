export async function createMultipartUpload(bucket, key, mimeType, metadata = {}) {
    return await bucket.createMultipartUpload(key, {
        httpMetadata: {
            contentType: mimeType || 'application/octet-stream'
        },
        customMetadata: metadata
    });
}

export function resumeMultipartUpload(bucket, key, uploadId) {
    return bucket.resumeMultipartUpload(key, uploadId);
}
