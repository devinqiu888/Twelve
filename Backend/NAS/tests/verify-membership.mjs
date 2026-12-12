import assert from 'node:assert/strict';

export async function approveTestMember(call, album, invitation, owner, friend, outsider) {
    const applications = '/applications';
    const members = album + '/members';
    const input = { invitation, name: '小陈', note: '周六一起爬山' };
    assert.equal((await call('/invitation',friend,'POST',{invitation})).mode,'approval');
    await call('/join',friend,'POST',{invitation},426);
    for (let n=0; n<2; n++) assert.equal((await call(applications,friend,'POST',input)).status,'pending');
    assert.equal((await call(applications,friend))[0].status,'pending');
    assert.equal((await call('',owner)).find(a => '/' + a.id === album).pendingCount,1);
    await call(album + '/items',friend,'GET',undefined,404);
    await call(members,friend,'GET',undefined,404);
    const queue = await call(members,owner);
    assert.equal(queue.requests.length,1);
    assert.equal(queue.requests[0].note,input.note);
    const id = queue.requests[0].id;
    const accepted = await call(members,owner,'POST',{action:'approve',id});
    assert.equal(accepted.members[0].name,input.name);
    assert.deepEqual(accepted.requests,[]);
    await call(members,owner,'POST',{action:'approve',id});
    await call(members,friend,'POST',{action:'mode',mode:'link'},403);
    assert.equal((await call('/invitation',friend,'POST',{invitation})).status,'joined');
    await call(applications,outsider,'POST',{...input,name:'小林'});
    const denied = (await call(members,owner)).requests[0].id;
    await call(members,owner,'POST',{action:'deny',id:denied});
    assert.equal((await call(applications,outsider,'POST',input)).status,'denied');
    await call(album + '/items',outsider,'GET',undefined,404);
    const storage = album + '/storage';
    const limits = await call(storage,owner);
    assert.equal(limits.ceilingMiB,5120);
    await call(storage,friend,'GET',undefined,403);
    await call(storage,owner,'PATCH',{...limits,quotaMiB:limits.ceilingMiB+1},409);
    const small = await call(storage,owner,'PATCH',{...limits,quotaMiB:2,liveMiB:1});
    assert.equal(small.quotaMiB,2);
    function part(size) { return {size,filename:'sample',sha256:'a'.repeat(64)}; }
    const draft = {id:crypto.randomUUID(),kind:'livePhoto',components:{original:part(600000),paired:part(600000)}};
    assert.equal((await call(album+'/uploads',owner,'POST',draft,413)).code,'ITEM_LIMIT');
    await call(storage,owner,'PATCH',limits);
    await call(members,owner,'POST',{action:'access',id,access:'view'});
    assert.equal((await call('',friend)).find(x=>'/'+x.id===album).access,'view');
    await call(album+'/uploads',friend,'POST',draft,403);
    await call(album+'/items/'+draft.id+'/original',friend,'POST',undefined,403);
    await call(members,owner,'POST',{action:'access',id,access:'contribute'});
    const expiring = await call(members,owner,'POST',{action:'expiry',days:'7'});
    assert.ok(expiring.expires>Date.now());
    await call(members,owner,'POST',{action:'expiry',days:'0'});
    return id;
}
