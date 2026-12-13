import {describe,it,expect,jest} from '@jest/globals';
import {InspectionsService} from './inspections.service';
const id='11111111-1111-4111-8111-111111111111';
const input={draftKey:id,draftVersion:1,organizationId:'org',certificateNumber:'123',inspectionDate:'2026-12-04',lat:51.1,lng:71.4,address:'GPS',owner:{fullName:'Owner',address:'Owner address'},vehicle:{vin:'VIN',plateNumber:'123',make:'Test',model:'Test'},cylinder:{serialNumber:'CYL',manufacturer:'Factory',shape:'Тороидальный',volumeLiters:54,fuelType:'СНГ',reducerName:'Reducer',controlUnitName:'ECU',producedAt:'2021-01-01'}};
const actor={sub:'inspector',phone:'test',roles:['inspection_org']};
function fixture(previous:unknown=null){
 const db={inspection:{findUnique:jest.fn(async()=>previous)},$transaction:jest.fn(async()=>id)};
 const service=new InspectionsService(db as never,{} as never,{} as never);
 const resolve=jest.spyOn(service as any,'reverseGeocode').mockResolvedValue('Астана, улица Тест 1');
 jest.spyOn(service,'detail').mockResolvedValue({id} as never);
 return {db,service,resolve};
}
describe('atomic inspector draft location',()=>{
 it('uses a server-resolved address rather than accepting a GPS placeholder from the form',async()=>{
  const f=fixture();await expect(f.service.saveInspectorDraft(actor,input)).resolves.toMatchObject({id});
  expect(f.resolve).toHaveBeenCalledWith(51.1,71.4);expect(f.db.$transaction).toHaveBeenCalledTimes(1);
 });
 it('retries rolled-back serializable conflicts without asking the editor to repeat',async()=>{
  const f=fixture();
  f.db.$transaction.mockRejectedValueOnce({code:'P2034'}).mockRejectedValueOnce({code:'P2010',meta:{code:'40001'}});
  await expect(f.service.saveInspectorDraft(actor,input)).resolves.toMatchObject({id});
  expect(f.db.$transaction).toHaveBeenCalledTimes(3);
  expect(f.resolve).toHaveBeenCalledTimes(1);
 });
 it('does not retry a genuine form validation failure',async()=>{
  const f=fixture();
  const {ConflictException}=await import('@nestjs/common');
  f.db.$transaction.mockRejectedValueOnce(new ConflictException('Черновик на другом устройстве'));
  await expect(f.service.saveInspectorDraft(actor,input)).rejects.toThrow('Черновик на другом устройстве');
  expect(f.db.$transaction).toHaveBeenCalledTimes(1);
 });
 it('rejects an unresolved address before writing even if the client supplied text',async()=>{
  const f=fixture();f.resolve.mockResolvedValue(undefined);
  await expect(f.service.saveInspectorDraft(actor,{...input,address:'Fake address'})).rejects.toThrow('Адрес инспекции не определился');
  expect(f.db.$transaction).not.toHaveBeenCalled();
 });
 it('reuses the original resolved point of the same owned inspection without geocoding again',async()=>{
  const f=fixture({id,createdById:actor.sub,organizationId:'org',lat:51.1,lng:71.4,address:'Астана, улица Тест 1'});
  await f.service.saveInspectorDraft(actor,input);expect(f.resolve).not.toHaveBeenCalled();
 });
 it('keeps the repaired address returned for a legacy inspection with an empty stored address',async()=>{
  const f=fixture({id,createdById:actor.sub,organizationId:'org',lat:51.1,lng:71.4,address:null});
  jest.spyOn(f.service as any,'requireStoredAddress').mockResolvedValue('Астана, исправленный адрес');
  await expect(f.service.saveInspectorDraft(actor,input)).resolves.toMatchObject({id});
  expect(f.resolve).not.toHaveBeenCalled();
 });
 it('rejects invalid coordinates before database or geocoder work',async()=>{
  const f=fixture();await expect(f.service.saveInspectorDraft(actor,{...input,lat:999})).rejects.toThrow('место проведения');
  expect(f.db.inspection.findUnique).not.toHaveBeenCalled();expect(f.resolve).not.toHaveBeenCalled();
 });
});

describe('bounded atomic save admission',()=>{
 it('admits two transactions, queues FIFO and frees a slot after an error',async()=>{
  const {saveInspectorDraft}=await import('./save-inspector-draft');
  const {ConflictException}=await import('@nestjs/common');
  const entered:number[]=[];
  const slots=new Map<number,{resolve:(id:string)=>void;reject:(err:Error)=>void}>();
  const waitTurn=()=>new Promise<void>(resolve=>setImmediate(resolve));
  const calls=[0,1,2,3].map(index=>{
   const db={$transaction:jest.fn(()=>new Promise<string>((resolve,reject)=>{
    entered.push(index);slots.set(index,{resolve,reject});
   }))};
   return saveInspectorDraft(db as never,{...actor,sub:'test-'+index},input);
  });
  const completed=Promise.allSettled(calls);
  await waitTurn();expect(entered).toEqual([0,1]);
  slots.get(1)!.reject(new ConflictException('Genuine stale form'));
  await waitTurn();expect(entered).toEqual([0,1,2]);
  slots.get(0)!.resolve(id);
  await waitTurn();expect(entered).toEqual([0,1,2,3]);
  slots.get(2)!.resolve(id);slots.get(3)!.resolve(id);
  const result=await completed;
  expect(result.map(x=>x.status)).toEqual(['fulfilled','rejected','fulfilled','fulfilled']);
  expect((result[1] as PromiseRejectedResult).reason).toHaveProperty('message','Genuine stale form');
 });
 it('expires a waiting save with typed 503 without starting a transaction',async()=>{
  const {saveInspectorDraft}=await import('./save-inspector-draft');
  const resolvers:Array<(id:string)=>void>=[];
  const held={$transaction:jest.fn(()=>new Promise<string>(resolve=>resolvers.push(resolve)))};
  const queued={$transaction:jest.fn(async()=>id)};
  jest.useFakeTimers({doNotFake:['setImmediate']});
  try{
   const first=[saveInspectorDraft(held as never,actor,input),saveInspectorDraft(held as never,actor,input)];
   const busy=saveInspectorDraft(queued as never,actor,input).catch(error=>error);
   expect(held.$transaction).not.toHaveBeenCalled();
   await jest.advanceTimersByTimeAsync(12000);
   const error=await busy;
   expect(error.getStatus()).toBe(503);
   expect(error.getResponse()).toMatchObject({code:'INSPECTION_SAVE_BUSY'});
   expect(queued.$transaction).not.toHaveBeenCalled();
   for(const resolve of resolvers)resolve(id);
   await Promise.all(first);
  }finally{
   for(const resolve of resolvers)resolve(id);
   jest.useRealTimers();
  }
 });
});
