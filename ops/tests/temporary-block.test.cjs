const test=require('node:test'),assert=require('node:assert/strict'),{block}=require('../temporary-block.cjs');
const target={id:'one',fullName:'Агайдаров Абылай',memberships:[{}]};
test('refuses mismatched and ambiguous accounts',async()=>{
 for(const rows of [[],[target,target],[{...target,fullName:'Другой Абылай'}],[{...target,memberships:[]}]]){
 assert.equal(await block({user:{findMany:async()=>rows}},new Date()),'ACCOUNT_NOT_ELIGIBLE');
 }
});
test('one user, only block and revoke',async()=>{
 const tx={user:{findMany:async()=>[target],update:async x=>assert.deepEqual(x,{where:{id:'one'},data:{isBlocked:true}}),count:async()=>1},$queryRaw:async()=>{},auditLog:{findFirst:async()=>null,create:async x=>assert.equal(x.data.entityId,'one')},session:{count:async()=>0,updateMany:async x=>assert.equal(x.where.userId,'one')}};
 assert.equal(await block(tx,new Date()),'BLOCK_VERIFIED');
});
