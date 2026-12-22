const {rename,renamed}=require('../inspector-name.cjs'),test=require('node:test'),assert=require('node:assert/strict');
test('exact names and suffix',()=>{
 assert.equal(renamed('ИМИШЕВ МАРАТ АСКАРОВИЧ'),'ИМИШЕВ МАРАТ Ералыевич');
 assert.equal(renamed('Имишев Марат'),'Имишев Марат Ералыевич');
 assert.equal(renamed('Имишев Маратбек'),null);
});
test('ambiguous or absent account is untouched',async()=>{
 for(const names of [[],['Имишев Марат','Имишев Марат']])assert.equal(await rename({auditLog:{findMany:async()=>[]},user:{findMany:async()=>names.map(fullName=>({fullName}))}}),'ACCOUNT_NOT_ELIGIBLE');
});
test('only name changes for matching inspector',async()=>{
 const u={id:'u',fullName:'Имишев Марат Аскарович'};
 const tx={user:{findMany:async()=>[u,{id:'other',fullName:'Агайдаров Абылай'}],updateMany:async q=>{assert.deepEqual(q,{where:u,data:{fullName:'Имишев Марат Ералыевич'}});return {count:1}},count:async()=>1},auditLog:{findMany:async()=>[{entityId:u.id,metadata:{newName:u.fullName}}],findFirst:async()=>null,create:async q=>assert.equal(q.data.entityId,'u')}};
 assert.equal(await rename(tx),'NAME_VERIFIED');
});
