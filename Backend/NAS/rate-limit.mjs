import { httpError } from '../Cloud/errors.js';
export function limited(seconds=600) {
    const e=httpError(429,'RATE_LIMIT','请求过于频繁，请稍后重试'); e.retryAfter=seconds; return e;
}
// Reserve before expensive verification. Successful requests release their reservation.
export function publicBudgets() {
    const buckets=new Map();
    let nextSweep=0;
    return async (purpose,peer,limit,fn,failOnly=false)=>{
        const now=Date.now();
        if(now>=nextSweep){for(const [k,b] of buckets) if(b.until<=now) buckets.delete(k);nextSweep=now+30000;}
        const keys=[[purpose+':*',limit*16],[purpose+':'+peer,limit]];
        const slots=keys.map(([key,max])=>{
            let b=buckets.get(key);
            if(!b||b.until<=now){
                if(!b && buckets.size>=8192) throw limited(60);
                b={n:0,until:now+60000};buckets.set(key,b);
            }
            if(b.n>=max)throw limited(Math.max(1,Math.ceil((b.until-now)/1000)));
            return b;
        });
        slots.forEach(b=>b.n++);
        const result=await fn();
        if(failOnly)slots.forEach(b=>b.n--);
        return result;
    };
}
