export function requireBucket(env) {
    if (!env.CLOUDSTORAGE_BUCKET) {
        const error = new Error('CloudStorage bucket is not configured');
        error.status = 500;
        error.code = 'STORAGE_NOT_CONFIGURED';
        throw error;
    }
    return env.CLOUDSTORAGE_BUCKET;
}
