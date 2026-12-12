import assert from 'node:assert/strict';
import test from 'node:test';
import { spawn,execFileSync } from 'node:child_process';
import { randomUUID,randomBytes,createHash } from 'node:crypto';
import { mkdtemp,rm,readFile,mkdir,open } from 'node:fs/promises';
import { DatabaseSync } from 'node:sqlite';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { once } from 'node:events';
import { createServer } from 'node:https';
import { request } from 'node:http';
import { fileURLToPath } from 'node:url';
import { createNASServer } from '../server.mjs';

function devtools(dir){
    const proc=spawn(process.env.CHROME_BIN,['--headless','--no-first-run','--disable-background-networking','--disable-component-update',
        '--remote-debugging-pipe','--ignore-certificate-errors','--user-data-dir='+dir,'about:blank'],{stdio:['ignore','ignore','ignore','pipe','pipe']});
    const waiting=new Map();let seq=0,buf='';
    proc.stdio[4].setEncoding('utf8').on('data',chunk=>{
        buf+=chunk;let pos;
        while((pos=buf.indexOf('\0'))>=0){
            const m=JSON.parse(buf.slice(0,pos));buf=buf.slice(pos+1);const w=waiting.get(m.id);
            if(w){waiting.delete(m.id);m.error?w.reject(Error(m.error.message)):w.resolve(m.result);}
        }
    });
    const closed=once(proc,'close');closed.finally(()=>{for(const w of waiting.values())w.reject(Error('browser closed'));});
    return {send(method,params={},sessionId){return new Promise((resolve,reject)=>{
        const id=++seq;waiting.set(id,{resolve,reject});proc.stdio[3].write(JSON.stringify({id,method,params,sessionId})+'\0');
    });},async close(){proc.kill();await closed;}};
}
test('browser passkey setup/login, edit, dissolve while receiving, restore and revoke', {skip:!process.env.CHROME_BIN,timeout:90000},async t=>{
    // All credentials, certificates, media and the browser profile are ephemeral test fixtures.
    const dir=await mkdtemp(join(tmpdir(),'pp-browser-'));let nas,browser,proxy;
    t.after(async()=>{await browser?.close();await nas?.close();if(proxy?.listening)await new Promise(r=>proxy.close(r));await rm(dir,{recursive:true,force:true,maxRetries:10,retryDelay:100});});
    execFileSync('openssl',['req','-x509','-newkey','rsa:2048','-nodes','-keyout',join(dir,'key'),'-out',join(dir,'cert'),'-days','1','-subj','/CN=localhost'],{stdio:'ignore'});
    proxy=createServer({key:await readFile(join(dir,'key')),cert:await readFile(join(dir,'cert'))},(req,res)=>{
        const upstream=request({socketPath:join(dir,'ops-socket/admin.sock'),method:req.method,path:req.url,headers:req.headers},r=>{
            res.writeHead(r.statusCode,r.headers);r.pipe(res);
        });upstream.on('error',()=>res.writeHead(502).end());req.pipe(upstream);
    });
    proxy.listen(0,'127.0.0.1');await once(proxy,'listening');const origin='https://localhost:'+proxy.address().port;
    const config={publicOrigin:'https://photos.example',adminOrigin:origin,dataDir:dir,mode:'device'};
    async function start(){nas=await createNASServer(config);nas.server.listen(0,'127.0.0.1');await once(nas.server,'listening');}
    await start();
    const pair=action=>execFileSync(process.execPath,[fileURLToPath(new URL('../console-pair.mjs',import.meta.url)),action],{env:{...process.env,DATA_DIR:dir},encoding:'utf8'}).trim();
    const code=pair('pair'), owner=randomBytes(32).toString('hex'),other=randomBytes(32).toString('hex'),id=randomUUID(),sibling=randomUUID();
    const password=execFileSync(process.execPath,[fileURLToPath(new URL('../connection-password.mjs',import.meta.url)),'rotate'],{env:{...process.env,DATA_DIR:dir},encoding:'utf8'}).trim();
    const grant=await (await fetch('http://127.0.0.1:'+nas.server.address().port+'/friend-albums/connection',{method:'POST',body:JSON.stringify({password})})).json();
    const call=(path,token=owner,input,method=input?'POST':'GET')=>fetch('http://127.0.0.1:'+nas.server.address().port+path,{method,headers:{Authorization:'Bearer '+token,'X-Twelve-Connection':grant.token,'Content-Type':'application/json'},body:input?JSON.stringify(input):undefined});
    const api='/friend-albums',album=api+'/'+id;
    assert.equal((await call(api,owner,{id,title:'测试相册'})).status,200);
    assert.equal((await call(api,other,{id:sibling,title:'其他人的相册'})).status,200);
    const invite=(await (await call(album+'/invite')).json()).url.split('/').at(-1);
    const item=randomUUID(),tail='/friend-album-files/'+id+'/'+item;
    const data=Buffer.alloc(32,'a'),manifest={id:item,kind:'photo',components:{original:{filename:'sample.jpg',size:data.length,sha256:createHash('sha256').update(data).digest('hex')}}};
    const token=(await (await call(album+'/uploads',owner,manifest)).json()).token;
    const part=await fetch('http://127.0.0.1:'+nas.server.address().port+tail+'/original/parts/1',{method:'PUT',headers:{Authorization:'Bearer '+token},body:data});assert.equal(part.status,200);
    assert.equal((await call(tail+'/complete',token,undefined,'POST')).status,200);
    const ticket=(await (await call(album+'/items/'+item+'/original',owner,undefined,'POST')).json()).token;
    browser=devtools(join(dir,'browser'));const {targetId}=await browser.send('Target.createTarget',{url:'about:blank'});
    const {sessionId}=await browser.send('Target.attachToTarget',{targetId,flatten:true});const send=(m,p)=>browser.send(m,p,sessionId);
    await send('WebAuthn.enable');await send('WebAuthn.addVirtualAuthenticator',{options:{protocol:'ctap2',transport:'internal',hasResidentKey:true,hasUserVerification:true,isUserVerified:true,automaticPresenceSimulation:true}});
    await send('Page.navigate',{url:origin});
    async function js(expression){
        const r=await send('Runtime.evaluate',{expression,awaitPromise:true,returnByValue:true,userGesture:true});
        if(r.exceptionDetails)throw Error(r.exceptionDetails.exception?.description??r.exceptionDetails.text);return r.result.value;
    }
    async function wait(expr){for(let i=0;i<100;i++){if(await js(expr))return;await new Promise(r=>setTimeout(r,60));}
        throw Error('Page did not reach '+expr+': '+await js('document.body.innerText'));}
    await wait("typeof verify==='function'");
    await js("document.getElementById('code').value="+JSON.stringify(code)+";document.getElementById('register').click()");
    await wait("!document.getElementById('library').hidden");assert.match(await js("document.getElementById('rows').innerText"),/其他人的相册/);
    await js("document.getElementById('site-open').click()");await wait("!document.getElementById('site').hidden");
    assert.match(await js("document.getElementById('site-invites').innerText"),/无需邀请码/);
    assert.match(await js("document.getElementById('site-identities').innerText"),/暂停访问/);
    await js("document.getElementById('site-back').click()");await wait("!document.getElementById('library').hidden");
    await js("document.getElementById('logout').click()");await wait("!document.getElementById('gate').hidden && typeof verify==='function'");
    await js("document.getElementById('login').click()");await wait("!document.getElementById('library').hidden");
    await js('openAlbum('+JSON.stringify(id)+')');assert.match(await js("document.getElementById('record').innerText"),/设备 /);
    await js("const form=document.querySelector('#record form'); form.querySelector('input').value='归档样本';form.requestSubmit()");
    await wait("document.querySelector('#record h1').textContent==='归档样本'");
    assert.equal((await (await call(api)).json())[0].title,'归档样本');
    const second=randomUUID(),up=(await (await call(album+'/uploads',owner,{...manifest,id:second})).json()).token;
    const slow=request({host:'127.0.0.1',port:nas.server.address().port,method:'PUT',path:'/friend-album-files/'+id+'/'+second+'/original/parts/1',
        headers:{Authorization:'Bearer '+up,'Content-Length':data.length}});
    const interrupted=new Promise(resolve=>{slow.on('error',()=>resolve(true));slow.on('response',()=>resolve(false));});slow.write(data.subarray(0,1));
    // Keep a download open past the socket buffers, using a sparse disposable fixture.
    const large=randomUUID(),largeDir=join(dir,'media',id,large),length=32*1024**2;
    await mkdir(largeDir,{recursive:true});const file=await open(join(largeDir,'original'),'w');
    await file.truncate(length);await file.close();
    const sqlite=new DatabaseSync(join(dir,'albums.sqlite'));
    try{sqlite.prepare("INSERT INTO friend_album_media SELECT id,?,owner,'photo',?,?,'ready',? FROM friend_albums WHERE id=?")
        .run(large,JSON.stringify({original:{size:length,filename:'large.jpg',sha256:'0'.repeat(64)}}),length,Date.now(),id);}finally{sqlite.close();}
    const bigTicket=(await (await call(album+'/items/'+large+'/original',owner,undefined,'POST')).json()).token;
    const download=request({host:'127.0.0.1',port:nas.server.address().port,path:'/friend-album-files/'+id+'/'+large+'/files/original',
        headers:{Authorization:'Bearer '+bigTicket}});
    const response=once(download,'response');download.end();const [stream]=await response;
    assert.equal(stream.statusCode,200);stream.pause();
    const danger="document.querySelector('#record details input').value='归档样本';document.querySelector('#record details button').click()";
    await js(danger);await wait("document.querySelector('#record small').textContent==='RECYCLE BIN'");
    assert.equal(await interrupted,true);assert.deepEqual(await (await call(api)).json(),[]);
    const aborted=new Promise(resolve=>{stream.on('aborted',()=>resolve(true));stream.on('end',()=>resolve(false));stream.on('error',()=>resolve(true));});
    stream.resume();assert.equal(await aborted,true);
    assert.equal((await call(tail+'/files/original',ticket)).status,404);assert.equal((await call(api+'/invitation',other,{invitation:invite})).status,404);
    assert.equal((await (await call(api,other)).json())[0].id,sibling);
    await nas.close();nas=null;await start();
    await js("verify('login').then(()=>openAlbum("+JSON.stringify(id)+"))");await js(danger);
    await wait("document.querySelector('#record small').textContent==='ALBUM'");
    assert.equal((await call(tail+'/files/original',ticket)).status,401);
    assert.equal((await call(api+'/invitation',other,{invitation:invite})).status,404);
    const fresh=(await (await call(album+'/items/'+item+'/original',owner,undefined,'POST')).json()).token;
    assert.deepEqual(Buffer.from(await (await call(tail+'/files/original',fresh)).arrayBuffer()),data);
    const status=await js("fetch('/albums/"+id+"/edit',{method:'POST',headers:{'Content-Type':'application/json'},body:'{}'}).then(r=>r.status)");
    assert.equal(status,403);pair('revoke');assert.equal(await js("fetch('/albums').then(r=>r.status)"),401);
});
