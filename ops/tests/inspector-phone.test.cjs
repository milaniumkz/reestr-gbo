const {change}=require('../inspector-phone.cjs'),assert=require('node:assert/strict'),test=require('node:test');
const u={id:'one',phone:'+77003985431',fullName:'Джумадиев Арман',memberships:[{}]};
const mock=(rows,phone='')=>({user:{findMany:async q=>q.where?rows:[{phone}],updateMany:async q=>{assert.deepEqual(q.data,{phone:'+77003115010'});assert.equal(q.where.id,'one');return {count:1}},count:async()=>1},auditLog:{findFirst:async()=>null,create:async()=>{}}});
test('only matching inspector',async()=>{for(const r of [[],[u,u],[{...u,fullName:'Иной Арман'}],[{...u,memberships:[]}]])assert.equal(await change(mock(r)),'ACCOUNT_NOT_ELIGIBLE')});
test('duplicate formats',async()=>{for(const n of ['87003115010','7003115010','+7 700 311 50 10'])assert.equal(await change(mock([u],n)),'PHONE_BUSY')});
test('only phone',async()=>assert.equal(await change(mock([u])),'PHONE_VERIFIED'));
