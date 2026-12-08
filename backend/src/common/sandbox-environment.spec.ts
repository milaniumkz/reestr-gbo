import {validAppSubscription} from '../notifications/web-release.service';
import {describe,it,expect} from '@jest/globals';
import {assertSandboxConfiguration,corsOrigins,SANDBOX_ORIGIN} from './sandbox-environment';
function config():NodeJS.ProcessEnv{return {
 APP_ENVIRONMENT:'sandbox',NODE_ENV:'production',HOST:'127.0.0.1',PORT:'3102',
 DATABASE_URL:'postgresql://reestr_test:secret@127.0.0.1:55432/reestr_test',REDIS_URL:'redis://:secret@127.0.0.1:6381/0',
 STORAGE_DRIVER:'local',LOCAL_STORAGE_PATH:'/opt/reestr-test/data/storage',IDENTITY_STORAGE_DIR:'/opt/reestr-test/data/private',S3_BUCKET:'reestr-test',MEDIA_SIGNING_ENABLED:'true',
 MEDIA_PUBLIC_ORIGIN:SANDBOX_ORIGIN,PUBLIC_API_URL:SANDBOX_ORIGIN+'/api/v1',IDENTITY_ENGINE_URL:'http://127.0.0.1:8095',WEB_RELEASE_FILE:'/opt/reestr-test/app/web/release.json',TECH_VERSION_PATH:'/opt/reestr-test/app/VERSION',TECH_MONITOR_STATE_PATH:'/opt/reestr-test/data/monitor/state.json',TECH_PANEL_ENABLED:'false',SMS_PROVIDER:'mock',PAYMENT_PROVIDER:'mock',ALLOW_MOCK_PROVIDERS:'true',
 JWT_ACCESS_SECRET:'a'.repeat(64),JWT_REFRESH_SECRET:'b'.repeat(64),MEDIA_SIGNING_SECRET:'c'.repeat(64),STORAGE_ENCRYPTION_KEY:'d'.repeat(64),TECH_PANEL_ENCRYPTION_KEY:'e'.repeat(64),
};}
describe('sandbox isolation',()=>{
 it('accepts only the independent database, files, cache and providers',()=>{expect(()=>assertSandboxConfiguration(config())).not.toThrow();});
 it.each([
 ['DATABASE_URL','postgresql://reestr_test:secret@127.0.0.1:5432/reestr'],
 ['DATABASE_URL','postgresql://owner:secret@127.0.0.1:55432/reestr_test'],
 ['DATABASE_URL','postgresql://reestr_test:secret@db.example:55432/reestr_test'],
 ['REDIS_URL','redis://:secret@127.0.0.1:6379/0'],
 ['LOCAL_STORAGE_PATH','/opt/reestr/storage'],['IDENTITY_STORAGE_DIR','/opt/reestr/storage/private'],
 ['MEDIA_PUBLIC_ORIGIN','https://ersigbo.kz'],['PUBLIC_API_URL','https://ersigbo.kz/api/v1'],
 ['IDENTITY_ENGINE_URL','http://127.0.0.1:8091'],['WEB_RELEASE_FILE','/opt/reestr/app/build/web/release.json'],
 ['SMS_HTTP_URL','https://sms.example'],['PAYMENT_HTTP_TOKEN','real-token'],['STORAGE_DRIVER','s3'],
 ['JWT_ACCESS_SECRET','weak'],['TECH_PANEL_ENABLED','true'],['ALLOW_MOCK_PROVIDERS','false'],
 ])('refuses unsafe %s without exposing its value', (key,value)=>{expect(()=>assertSandboxConfiguration({...config(),[key]:value})).toThrow(/Sandbox/);});
 it('refuses shared authentication/media secrets',()=>{const c=config();c.MEDIA_SIGNING_SECRET=c.JWT_ACCESS_SECRET;expect(()=>assertSandboxConfiguration(c)).toThrow();});
 it('does not change production startup or its allowed origins',()=>{expect(()=>assertSandboxConfiguration({NODE_ENV:'production'})).not.toThrow();expect(corsOrigins({NODE_ENV:'production'})).toEqual(['https://ersigbo.kz','https://89-207-255-42.sslip.io']);});
 it('does not allow the production browser origin to call the sandbox',()=>{expect(corsOrigins(config())).toEqual([SANDBOX_ORIGIN]);});
 it('keeps web-push subscriptions scoped to the sandbox origin and its own keys',()=>{
  const saved=process.env.APP_ENVIRONMENT;
  const body={subscription:{endpoint:'https://fcm.googleapis.com/fcm/send/test',keys:{p256dh:'a'.repeat(87),auth:'b'.repeat(22)}}};
  try {process.env.APP_ENVIRONMENT='sandbox';expect(validAppSubscription(body,SANDBOX_ORIGIN)).toBe(true);expect(validAppSubscription(body,'https://ersigbo.kz')).toBe(false);
   delete process.env.APP_ENVIRONMENT;expect(validAppSubscription(body,SANDBOX_ORIGIN)).toBe(false);
  } finally {if(saved===undefined)delete process.env.APP_ENVIRONMENT;else process.env.APP_ENVIRONMENT=saved;}
 });

});
