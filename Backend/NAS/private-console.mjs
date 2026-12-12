import { createServer } from 'node:http';
import { mkdir,chmod,lstat,unlink,readFile } from 'node:fs/promises';
import { join } from 'node:path';
import { once } from 'node:events';
import { httpError } from '../Cloud/errors.js';
import { uuid } from './operations.mjs';
import { consoleAuth,digest } from './console-auth.mjs';

export async function privateConsole(db,ops,folder,origin,body,admission,site){
    const dir=join(folder,'ops-socket'), path=join(dir,'admin.sock');
    await mkdir(dir,{recursive:true,mode:0o700});
    if(!(await lstat(dir)).isDirectory())throw new Error('Invalid console socket directory');
    await chmod(dir,0o700);
    // Only the process holding this data directory's writer lock can reach this startup path.
    try{if(!(await lstat(path)).isSocket())throw new Error('Unexpected file at console socket path');await unlink(path);}
    catch(e){if(e.code!=='ENOENT')throw e;}
    const auth=consoleAuth(db,ops,origin),host=new URL(origin).host;
    const files=new Map(await Promise.all([['/','index.html','text/html'],['/console.js','console.js','application/javascript'],['/console.css','console.css','text/css']]
        .map(async ([route,file,type])=>[route,{type,data:await readFile(new URL('./console/'+file,import.meta.url))}])));
    const missing=()=>httpError(404,'NOT_FOUND','地址不存在');
    async function dispatch(req,res){
        if(req.headers.host!==host || req.headers['sec-fetch-site']==='cross-site') throw httpError(403,'ORIGIN','来源不匹配');
        const url=new URL(req.url,origin), route=url.pathname;
        if(req.method==='GET'&&files.has(route)){
            const f=files.get(route);res.writeHead(200,{'Content-Type':f.type+'; charset=utf-8'}).end(f.data);return;
        }
        if(req.method==='POST'){
            if(req.headers.origin!==origin||req.headers['content-type']?.split(';')[0]!=='application/json')throw httpError(403,'ORIGIN','请求来源不匹配');
            if(route==='/auth/start')return auth.start(req,await body(req));
            if(route==='/auth/finish')return auth.finish(req,res,await body(req));
            if(route==='/auth/logout'){auth.logout(req,res);return {ok:true};}
        }
        const s=auth.session(req,req.method!=='GET');
        if(route==='/session'&&req.method==='GET')return {csrf:s.csrf};
        if(req.method==='GET' && route==='/site/settings')return site.settings();
        if(req.method==='GET' && route==='/site/invites')return admission.invites.list(Number(url.searchParams.get('page')||0));
        if(req.method==='GET' && route==='/site/identities')return site.identities(Number(url.searchParams.get('page')||0));
        if(req.method==='POST' && route.startsWith('/site/')){
            const data=await body(req), current=auth.session(req,true);
            return site.change(route.slice(6),data,digest(current.id).slice(0,12));
        }
        if(route==='/albums'&&req.method==='GET'){
            const page=Number(url.searchParams.get('page')||0);
            if(!Number.isSafeInteger(page)||page<0||page>1000000)throw missing();
            return ops.list((url.searchParams.get('q')??'').slice(0,120),page);
        }
        const [,base,id,action,...tail]=route.split('/');
        if(base!=='albums'||!uuid.test(id)||tail.length)throw missing();
        if(req.method==='GET'&&!action)return ops.detail(id);
        if(req.method==='POST'&&['edit','dissolve','restore'].includes(action)){
            const input=await body(req);auth.session(req,true);
            if(action!=='edit')auth.consume(s,id,action,input.version);
            return ops.change(id,action,input,digest(s.id).slice(0,12));
        }
        throw missing();
    }
    const inFlight=new Set();
    const server=createServer({headersTimeout:10000,requestTimeout:20000,maxHeaderSize:8192},(req,res)=>{
        res.setHeader('Cache-Control','no-store');res.setHeader('X-Content-Type-Options','nosniff');
        res.setHeader('Referrer-Policy','no-referrer');
        res.setHeader('Content-Security-Policy',"default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; frame-ancestors 'none'; form-action 'none'; base-uri 'none'");
        const send=(code,data)=>res.writeHead(code,{'Content-Type':'application/json; charset=utf-8'}).end(JSON.stringify(data));
        const work=dispatch(req,res).then(data=>{if(data!==undefined)send(200,data);}).catch(e=>{
            if(res.headersSent||res.destroyed)return;
            if(e.retryAfter)res.setHeader('Retry-After',String(e.retryAfter));
            send(e.status||500,{error:e.status?e.message:'管理服务暂不可用'});
        }).finally(()=>inFlight.delete(work));
        inFlight.add(work);
    });
    server.maxConnections=32;
    server.listen(path);await once(server,'listening');await chmod(path,0o600);
    return {async close(){await new Promise(resolve=>server.close(resolve));await Promise.allSettled([...inFlight]);}};
}
