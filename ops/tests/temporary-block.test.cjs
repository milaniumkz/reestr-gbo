const test=require('node:test'),assert=require('node:assert/strict');
const {block}=require('../temporary-block.cjs');
const row=(id,fullName,phone)=>({id,fullName,phone,memberships:[{}]});
const a=row(1,'Джумадиев Арман','87003115010'),b=row(2,'Ағайдаров Абылай','+77003985425'),c=row(3,a.fullName,'+77003985431');
async function check(rows,expected,code){
 const blocked=[],sessions=[];
 const tx={user:{findMany:async()=>rows,update:async q=>blocked.push(q.where.id),count:async()=>1},$queryRaw:async()=>{},auditLog:{findFirst:async()=>null,create:async()=>{}},session:{updateMany:async q=>sessions.push(q.where.userId),count:async()=>0}};
 assert.equal(await block(tx,new Date()),code);
 assert.deepEqual(blocked,expected);assert.deepEqual(sessions,expected);
}
test('both numbers',()=>check([a,b,c],[1,2,3],'BLOCK_VERIFIED'));
test('unrelated holder',()=>check([a,b,{...c,fullName:'Other'}],[1,2],'REFERENCE_ABSENT'));
test('missing',()=>check([a],[],'ACCOUNT_NOT_ELIGIBLE'));
