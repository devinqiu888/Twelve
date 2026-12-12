export function handleError(c, error) {
    if (error.retryAfter) c.header('Retry-After', String(error.retryAfter));
    return c.json({ error: error.message || 'Internal server error', code: error.code || 'INTERNAL_ERROR' }, error.status || 500);
}
