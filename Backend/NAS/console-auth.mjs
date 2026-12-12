import {adminSessionSeconds} from '../Cloud/inviteOptions.js';
import { randomBytes,createHash } from 'node:crypto';
import { generateRegistrationOptions, verifyRegistrationResponse, generateAuthenticationOptions, verifyAuthenticationResponse } from '@simplewebauthn/server';
import { httpError } from '../Cloud/errors.js';
import { limited, publicBudgets } from './rate-limit.mjs';
import { transaction,uuid } from './operations.mjs';

export const digest=x=>createHash('sha256').update(x).digest('hex');
const random=()=>randomBytes(32).toString('base64url');
const denied=()=>httpError(401,'CONSOLE_AUTH','需要验证 NAS 管理员身份');
const cookie='__Host-TwelveOps';
const attributes='; Path=/; Secure; HttpOnly; SameSite=Strict';
export function consoleAuth(db,ops,origin) {
    const sessions=new Map(), flows=new Map(), rpID=new URL(origin).hostname, issue=publicBudgets();
    const key=()=>db.prepare('SELECT * FROM nas_passkey WHERE slot=1').get();
    const bootstrap=()=>JSON.parse(db.prepare("SELECT value FROM nas_settings WHERE name='console-bootstrap'").get()?.value??'null');
    const validBoot=hash=>{const b=bootstrap();return !!b&&b.hash===hash&&b.until>Date.now()&&!key();};
    const cookieID=req=>req.headers.cookie?.split(/;\s*/).find(x=>x.startsWith(cookie+'='))?.slice(cookie.length+1);
    function session(req,write) {
        const token=cookieID(req), s=sessions.get(token);
        if(!s || s.until<=Date.now() || s.id!==key()?.id){sessions.delete(token);throw denied();}
        if(write && req.headers['x-console-csrf']!==s.csrf) throw httpError(403,'CSRF','请刷新后台');
        return s;
    }
    async function budget(bucket,fn) {
        const now=Date.now();
        db.prepare('DELETE FROM nas_throttle WHERE expires<=?').run(now);
        const row=db.prepare('SELECT * FROM nas_throttle WHERE bucket=?').get(bucket);
        if(row && row.n>=5) throw limited(Math.ceil((row.expires-now)/1000));
        db.prepare('INSERT INTO nas_throttle VALUES(?,1,?) ON CONFLICT(bucket) DO UPDATE SET n=n+1').run(bucket,now+600000);
        try {
            const value=await fn();
            db.prepare('UPDATE nas_throttle SET n=max(0,n-1) WHERE bucket=? AND expires=?').run(bucket,row?.expires??now+600000);
            return value;
        } catch(e){ops.audit('console',null,'failed:'+bucket);throw e;}
    }
    async function start(req,input) {
        const {kind}=input;
        if(!['register','login','dissolve','restore'].includes(kind)) throw denied();
        const sensitive=['dissolve','restore'].includes(kind);
        if(sensitive){session(req,true);if(!uuid.test(input.album)||!Number.isSafeInteger(input.version))throw denied();}
        return budget('start:'+kind,async ()=>{
            const hash=digest(typeof input.code==='string'?input.code:'');
            const k=key();if(kind==='register'?!validBoot(hash):!k)throw denied();
            for(const [f,v] of flows) if(v.expires<=Date.now())flows.delete(f);
            if(flows.size>=64)throw limited(60);
            const options=kind==='register'?await generateRegistrationOptions({rpID,rpName:'拾贰 NAS',userName:'NAS operator',
                supportedAlgorithmIDs:[-7,-257],attestationType:'none',authenticatorSelection:{userVerification:'required',residentKey:'preferred'}}):
                await generateAuthenticationOptions({rpID,allowCredentials:[{id:k.id}],userVerification:'required'});
            const flow=random();flows.set(flow,{kind,hash,k,challenge:options.challenge,expires:Date.now()+90000,
                token:sensitive?cookieID(req):null,album:input.album,version:input.version});
            return {flow,options};
        });
    }
    async function finish(req,res,input) {
        const f=flows.get(input.flow);flows.delete(input.flow);
        return budget('verify:'+(f?.kind??'unknown'),async ()=>{
            if(!f||f.expires<=Date.now())throw denied();
            const response=input.credential;
            const params={response,expectedChallenge:f.challenge,expectedOrigin:origin,expectedRPID:rpID,requireUserVerification:true};
            let id;
            if(f.kind==='register'){
                let result;try{result=await verifyRegistrationResponse({...params,supportedAlgorithmIDs:[-7,-257]});}catch{throw denied();}
                if(!result.verified)throw denied();
                const c=result.registrationInfo.credential;
                transaction(db,()=>{
                    if(!validBoot(f.hash))throw denied();
                    db.prepare('INSERT INTO nas_passkey VALUES(1,?,?,?)').run(c.id,c.publicKey,c.counter);
                    db.prepare("DELETE FROM nas_settings WHERE name='console-bootstrap'").run();
                    ops.audit('terminal-pair',null,'register');
                });id=c.id;
            } else {
                if(f.token && (f.token!==cookieID(req)||!session(req,true)))throw denied();
                const k=key();if(!k||k.id!==f.k.id||response?.id!==k.id)throw denied();
                let result;try{result=await verifyAuthenticationResponse({...params,credential:{id:k.id,publicKey:k.pub,counter:k.counter}});}catch{throw denied();}
                if(!result.verified||!db.prepare('UPDATE nas_passkey SET counter=? WHERE slot=1 AND id=? AND counter=?')
                    .run(result.authenticationInfo.newCounter,k.id,k.counter).changes)throw denied();
                id=k.id;
                if(f.token){
                    const s=session(req,true);s.proof={album:f.album,action:f.kind,version:f.version,until:Date.now()+60000};
                    return {ok:true};
                }
            }
            for(const [t,s] of sessions)if(s.until<=Date.now())sessions.delete(t);
            if(sessions.size>=32)sessions.delete(sessions.keys().next().value);
            sessions.delete(cookieID(req));
            const token=random(), csrf=random(); sessions.set(token,{id,csrf,until:Date.now()+adminSessionSeconds*1000});
            res.setHeader('Set-Cookie',cookie+'='+token+attributes+'; Max-Age='+adminSessionSeconds);ops.audit(digest(id).slice(0,12),null,'login');return {csrf};
        });
    }
    return {start:(req,input)=>issue('challenge','private-socket',60,()=>start(req,input)),finish,session,logout(req,res){session(req,true);sessions.delete(cookieID(req));res.setHeader('Set-Cookie',cookie+'=; Max-Age=0'+attributes);},
        consume(s,id,action,version){
            const proof=s.proof;delete s.proof;
            if(!proof||proof.album!==id||proof.action!==action||proof.version!==version||proof.until<=Date.now())throw denied();
        }};
}
