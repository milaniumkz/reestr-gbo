import {describe,it,expect,jest} from '@jest/globals';
import {InspectionsService} from './inspections.service';

function fixture() {
 const db={organization:{findUnique:jest.fn(async()=>({address:'Астана, Карталы 5/2'}))},certificate:{findUnique:jest.fn(async()=>null)},inspection:{findUnique:jest.fn(async()=>null),create:jest.fn(async({data}:any)=>({id:'inspection',...data}))},auditLog:{create:jest.fn(async()=>({}))}};
 const service=new InspectionsService(db as never,{} as never,{} as never);
 return {db,service};
}
const user={sub:'admin',phone:'test',roles:['super_admin']};
const input={organizationId:'org',vehicleId:'vehicle',certificateNumber:'10425',lat:49.9431171,lng:82.6561906,address:'Астана, подставленный адрес'};
describe('Actual inspection location',()=>{
 it('persists the point without waiting or trusting client address',async()=>{
  const f=fixture();const lookup=jest.spyOn(f.service as any,'reverseGeocode');
  expect(await f.service.create(user,input)).toMatchObject({address:'GPS: адрес уточняется',lat:input.lat,lng:input.lng});
  expect(lookup).not.toHaveBeenCalled();
  expect(f.db.auditLog.create).toHaveBeenCalledWith(expect.objectContaining({data:expect.objectContaining({metadata:expect.objectContaining({addressSource:'pending'})})}));
 });
 it('retries after restart and guards against point changes',async()=>{
  const row={id:'one',lat:51,lng:71,address:'GPS: адрес уточняется'};
  const updateMany=jest.fn(async()=>({count:1})),create=jest.fn(async()=>({}));
  const db={inspection:{findMany:async()=>[row]},$transaction:async(fn:any)=>fn({inspection:{updateMany},auditLog:{create}})};
  const worker=()=>new InspectionsService(db as never,{} as never,{} as never);
  const first=worker(),resolve=jest.spyOn(first as any,'reverseGeocode').mockResolvedValue(undefined);
  await first.processPendingAddresses();await first.processPendingAddresses();
  expect(resolve).toHaveBeenCalledTimes(1);expect(updateMany).not.toHaveBeenCalled();
  const second=worker();jest.spyOn(second as any,'reverseGeocode').mockResolvedValue('Астана, Тестовая');
  await second.processPendingAddresses();
  expect(updateMany).toHaveBeenCalledWith({where:row,data:{address:'Астана, Тестовая'}});
  expect(create).toHaveBeenCalledTimes(1);
  updateMany.mockResolvedValueOnce({count:0});
  await second.processPendingAddresses();
  expect(create).toHaveBeenCalledTimes(1);
 });
 it.each([{lat:undefined},{lng:undefined},{lat:91},{lng:181},{lat:''},{lat:NaN}])('rejects absent or invalid GPS: %p',async bad=>{
  const f=fixture();await expect(f.service.create(user,{...input,...bad})).rejects.toThrow('место проведения инспекции');
  expect(f.db.inspection.create).not.toHaveBeenCalled();
 });
 it('keeps location resolution blocked until a retry succeeds',async()=>{
  const f=fixture();const lookup=jest.spyOn(f.service as any,'reverseGeocode').mockResolvedValueOnce(undefined).mockResolvedValueOnce('Астана, улица Тестовая, д. 12');
  await expect(f.service.resolveLocation(input)).rejects.toThrow('Адрес инспекции не определился');
  expect(await f.service.resolveLocation(input)).toMatchObject({address:'Астана, улица Тестовая, д. 12',lat:input.lat,lng:input.lng});
  expect(lookup).toHaveBeenCalledTimes(2);
 });
});
