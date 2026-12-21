const test=require('node:test'),assert=require('node:assert/strict');
const {grant}=require('../identity-5425-once.cjs');
function fixture(){
 const u={id:'u',memberships:[{organizationId:'org'}],passwordVersion:1};
 const calls=[];
 const tx={user:{findMany:async()=>[u]},$queryRaw:async()=>{},auditLog:{findFirst:async()=>calls.find(c=>c.action),create:async x=>calls.push(x.data)},technicalSetting:{create:async x=>calls.push(x.data)},inspectorIdentityProfile:{findUnique:async()=>({})},session:{updateMany:async x=>calls.push(x.where),count:async()=>0}};
 return {tx,calls,u};
}
test('one grant and revocation scoped to one user',async()=>{
 const {tx,calls}=fixture();
 assert.equal(await grant(tx,new Date()),'NEXT_LOGIN_READY');
 assert.equal(await grant(tx,new Date()),'GRANT_ALREADY_USED');
 assert.equal(calls.length,3);
 assert.equal(calls[0].key,'support-next-login:u');
 assert.equal(calls[0].value.organizationId,'org');
 assert.deepEqual(calls[1],{userId:'u',revokedAt:null});
});
for(const patch of [{isBlocked:true},{mustChangePassword:true},{memberships:[]},{memberships:[{organizationId:'a'},{organizationId:'b'}]}])test('reject ineligible target '+JSON.stringify(patch),async()=>{const {tx,calls,u}=fixture();Object.assign(u,patch);assert.equal(await grant(tx,new Date()),'ACCOUNT_NOT_ELIGIBLE');assert.equal(calls.length,0)});
