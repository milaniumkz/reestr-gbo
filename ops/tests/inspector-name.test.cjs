const {rename,renamed}=require('../inspector-name.cjs'),test=require('node:test'),assert=require('node:assert/strict');
test('exact names and suffix',()=>{
 assert.equal(renamed('УАЛХАНОВ ИЛЬДАР АСКАРОВИЧ'),'Имишев Марат АСКАРОВИЧ');
 assert.equal(renamed('Уалхан Ильдар'),'Имишев Марат');
 assert.equal(renamed('Уалханов Ильдарбек'),null);
});
test('ambiguous or absent account is untouched',async()=>{
 for(const names of [[],['Уалханов Ильдар','Уалхан Ильдар']])assert.equal(await rename({user:{findMany:async()=>names.map(fullName=>({fullName}))}}),'ACCOUNT_NOT_ELIGIBLE');
});
test('only name changes for matching inspector',async()=>{
 const u={id:'u',fullName:'Уалханов Ильдар Аскарович'};
 const tx={user:{findMany:async()=>[u,{id:'other',fullName:'Агайдаров Абылай'}],updateMany:async q=>{assert.deepEqual(q,{where:u,data:{fullName:'Имишев Марат Аскарович'}});return {count:1}},count:async()=>1},auditLog:{findFirst:async()=>null,create:async q=>assert.equal(q.data.entityId,'u')}};
 assert.equal(await rename(tx),'NAME_VERIFIED');
});
