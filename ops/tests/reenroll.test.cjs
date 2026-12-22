const {reset}=require('../reenroll.cjs'),assert=require('node:assert/strict'),test=require('node:test');
const u={id:'u',fullName:'Джумадиев Арман',memberships:[{}]};
test('wrong user refused',async()=>{for(const row of [null,{...u,fullName:'Иной Арман'},{...u,memberships:[]}])await assert.rejects(reset({user:{findUnique:async()=>row}}),/Mismatch/)});
test('reset scoped to matched account, cleanup after commit',async()=>{
const removed=[],empty={count:async()=>0};
class Service{vault={remove:async(o,f)=>removed.push(o)};async reset(a,id){assert.equal(id,'u');await this.vault.remove(id,'test')}}
const tx={user:{findUnique:async()=>u},$queryRaw:async()=>{},auditLog:{findFirst:async q=>q.where.entityId==='u',create:async()=>{}},technicalSetting:{deleteMany:async()=>{}},session:empty,inspectorIdentityChallenge:empty,inspectorIdentityProfile:empty};
const cleanup=await reset(tx,Service);assert.equal(removed.length,0);await cleanup();assert.deepEqual(removed,['u']);
});
