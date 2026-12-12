export async function getObjectForResponse(bucket, key, requested = null) {
    const range = requested ? {offset:requested.start, length:requested.end-requested.start+1} : null;
    const options = range ? { range } : {};

    const object = await bucket.get(key, options);
    if (!object) {
        const error = new Error('Object not found');
        error.status = 404;
        error.code = 'OBJECT_NOT_FOUND';
        throw error;
    }

    return { object, range: object.range || range };
}
