import 'package:flutter_test/flutter_test.dart';
import 'package:reestr_ts_demo/data/api_client.dart';
import 'package:reestr_ts_demo/data/draft_write_recovery.dart';
import 'package:reestr_ts_demo/data/draft_transport_retry.dart';
void main(){
 const candidate=bool.fromEnvironment('PHOTO_408_CANDIDATE');
 const fields={'screen':19,'localDraftId':'draft','organizationId':'org','ownerName':'Tester'};
 Map<String,dynamic> row(int version,{bool photo=false,bool conflicting=false})=>{
  'id':'draft','userId':'owner','organizationId':'org','version':version,'fields':fields,
  'files':{'primary_vehicle':{'checksum':'preserved'},if(photo)'primary_cylinder':{'checksum':conflicting?'other':'original'}},
 };
 Future<Map<String,dynamic>> run(Future<Map<String,dynamic>> Function(int) write,Future<Map<String,dynamic>> Function() read)=>retryDraftTransport(
  ()=>recoverDraftWrite(write:write,read:read,id:'draft',owner:'owner',organizationId:'org',version:1,fields:fields,photoType:'primary_cylinder',photoChecksums:{'primary_cylinder':'original','primary_vehicle':'preserved'},knownPhotoChecksums:{'primary_vehicle':'preserved'},knownFields:fields),
  wait:(_) async{},
 );
 test('408 after commit recovers original, candidate avoids stale write and 409',()async{
  var writes=0, reads=0;
  final result=await run((v)async{
   expect(v,1);writes++;
   if(writes==1)throw const ApiException(408,'lost response after commit');
   throw const ApiException(409,'synthetic stale write rejected');
  },()async{reads++;return row(2,photo:true);});
  expect(result['version'],2);
  expect(writes,candidate?1:2);expect(reads,1);
 });
 test('408 before commit retains other photo and retries exactly once',()async{
  var writes=0,reads=0;
  final result=await run((v)async{
   expect(v,1);if(++writes==1)throw const ApiException(408,'before commit');
   return row(2,photo:true);
  },()async{reads++;return row(1);});
  expect(result['version'],2);
  expect(writes,2);expect(reads,candidate?1:0);
 });
 test('408 before commit followed by 408 after rebase commit confirms original without stale write',()async{
  var writes=0,reads=0;
  final result=await run((v)async{
   expect(v,1);writes++;
   if(writes<=2)throw const ApiException(408,'ambiguous transport');
   throw const ApiException(409,'stale old revision');
  },()async{reads++;return writes>=2?row(2,photo:true):row(1);});
  expect(result['version'],2);
  expect(writes,candidate?2:3);expect(reads,candidate?2:1);
 });
 test('408 then genuinely competing original is never overwritten',()async{
  var writes=0,reads=0;
  await expectLater(run((v)async{
   expect(v,1);if(++writes==1)throw const ApiException(408,'timeout');
   throw const ApiException(409,'stale');
  },()async{reads++;return row(2,photo:true,conflicting:true);}),throwsA(isA<ApiException>()));
  expect(reads,greaterThanOrEqualTo(1));expect(writes,lessThanOrEqualTo(3));
 });
 test('explicit terminal validation failure still makes no read or retry',()async{
  var writes=0,reads=0;
  await expectLater(run((v)async{writes++;throw const ApiException(403,'forbidden');},()async{reads++;return row(2);}),throwsA(isA<ApiException>()));
  expect(writes,1);expect(reads,0);
 });
}
