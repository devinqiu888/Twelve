import {httpError} from './errors.js';

export function inviteOptions(input = {}) {
    function integer(name, fallback, maximum) {
        const raw = input instanceof FormData ? input.get(name) : input?.[name];
        if (raw === null || raw === undefined) return fallback;
        if ((typeof raw !== 'number' && (typeof raw !== 'string' || !/^[1-9][0-9]*$/.test(raw))) ||
            !Number.isSafeInteger(Number(raw)) || Number(raw) < 1 || Number(raw) > maximum)
            throw httpError(400,'INVALID_INVITE_OPTIONS','准入名额须为 1–1000，有效期须为 1–365 天');
        return Number(raw);
    }
    return {maxUses:integer('maxUses',1,1000), days:integer('days',7,365)};
}

export const inviteFields = '<label>准入名额<input type="number" name="maxUses" min="1" max="1000" value="1" required></label>'+
    '<label>有效期（天）<input type="number" name="days" min="1" max="365" value="7" required></label>';
export const adminSessionSeconds = 7 * 24 * 3600;
