import { accountRequest } from '../shared/accounts.mjs';

export default {
    fetch(request, env) { return accountRequest(request, env.DB); },
};
