import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createHash, randomBytes, randomUUID } from 'node:crypto';
import { once } from 'node:events';
import { mkdtemp, mkdir, readFile, rm } from 'node:fs/promises';
import { request } from 'node:https';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import test from 'node:test';
import { createNASServer } from '../server.mjs';
import { provisionPassword } from '../connection-gate.mjs';
import { legacyInstance } from './legacy-instance.mjs';

test('optional public HTTPS serves full album flow on one port; admin remains private', async t => {
    const dir=await mkdtemp(join(tmpdir(),'pp-ingress-')), publicOrigin='https://photos.example:9443';
    const config={publicOrigin, dataDir:join(dir,'data'), mode:'device', adminOrigin:'https://ops.example'};
    let nas;
    t.after(async()=>{await nas?.close();await rm(dir,{recursive:true,force:true});});
    nas=await createNASServer(config);
    assert.equal(nas.httpsServer,undefined);
    await nas.close();nas=undefined;
    const cert=join(dir,'fullchain.pem'), key=join(dir,'privkey.pem');
    await assert.rejects(createNASServer({...config,publicTLSDir:dir}),{code:'ENOENT'});
    execFileSync('openssl',['req','-x509','-newkey','rsa:2048','-nodes','-keyout',key,'-out',cert,
        '-days','1','-subj','/CN=photos.example','-addext','subjectAltName=DNS:photos.example'],{stdio:'ignore'});
    const legacyDir=join(dir,'legacy');await mkdir(legacyDir);legacyInstance(legacyDir);
    await assert.rejects(createNASServer({...config,dataDir:legacyDir,publicTLSDir:dir}),/connection password/);
    nas=await createNASServer({...config,publicTLSDir:dir});
    const tls=nas.httpsServer;tls.listen(0,'127.0.0.1');await once(tls,'listening');
    const ca=await readFile(cert);
    function call(path,{method='GET',data,headers={}}={}){
        const bytes=data===undefined?undefined:Buffer.isBuffer(data)?data:Buffer.from(JSON.stringify(data));
        return new Promise((resolve,reject)=>{
            const req=request({hostname:'127.0.0.1',port:tls.address().port,servername:'photos.example',ca,agent:false,method,path,
                headers:{host:'photos.example:9443',...(bytes?{'Content-Length':bytes.length}:{}),...headers}},res=>{
                    const chunks=[];res.on('data',v=>chunks.push(v));res.on('error',reject);
                    res.on('end',()=>resolve({status:res.statusCode,body:Buffer.concat(chunks),headers:res.headers}));
                });req.on('error',reject);req.end(bytes);
        });
    }
    async function json(path,options){const r=await call(path,options);assert.equal(r.status,200,r.body.toString());return JSON.parse(r.body);}
    assert.equal((await json('/friend-albums/server-info')).transferBaseURL,publicOrigin+'/friend-album-files');
    assert.equal((await json('/friend-album-files/server-info')).version,1);
    assert.match((await call('/friend-albums/connect')).body.toString(),/photos\.example(%3A|:)9443/i);
    assert.equal((await call('/albums')).status,404);
    assert.equal((await call('/auth/start',{method:'POST'})).status,404);
    assert.equal((await call('/friend-albums')).status,403);
    const db=new DatabaseSync(join(config.dataDir,'albums.sqlite'));let password;
    try{password=provisionPassword(db);}finally{db.close();}
    const {token}=await json('/friend-albums/connection',{method:'POST',data:{password}});
    const headers={'X-Twelve-Connection':token,Authorization:'Bearer '+randomBytes(32).toString('hex')};
    const id=randomUUID(),item=randomUUID(),album='/friend-albums/'+id,files='/friend-album-files/'+id+'/'+item;
    await json('/friend-albums',{method:'POST',data:{id,title:'家庭'},headers});
    const {url}=await json(album+'/invite',{headers});
    assert.equal(new URL(url).origin,publicOrigin);assert.equal((await call(new URL(url).pathname)).status,200);
    const content=Buffer.from('one public endpoint');
    const grant=await json(album+'/uploads',{method:'POST',headers,data:{id:item,kind:'photo',components:{
        original:{filename:'photo.jpg',size:content.length,sha256:createHash('sha256').update(content).digest('hex')}}}});
    const up={Authorization:'Bearer '+grant.token};
    await json(files+'/original/parts/1',{method:'PUT',headers:up,data:content});
    await json(files+'/complete',{method:'POST',headers:up});
    const ticket=await json(album+'/items/'+item+'/original',{method:'POST',headers});
    const range=await call(files+'/files/original',{headers:{Authorization:'Bearer '+ticket.token,Range:'bytes=1-5'}});
    assert.equal(range.status,206);assert.deepEqual(range.body,content.subarray(1,6));
});
