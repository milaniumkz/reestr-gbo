/** Fail closed before opening any connection when this is the isolated sandbox. */
export const SANDBOX_ORIGIN = 'https://test.89-207-255-42.sslip.io';
export function assertSandboxConfiguration(env: NodeJS.ProcessEnv) {
  if (env.APP_ENVIRONMENT !== 'sandbox') return;
  const equal: Record<string, string> = {
    NODE_ENV: 'production', HOST: '127.0.0.1', PORT: '3102',
    STORAGE_DRIVER: 'local', LOCAL_STORAGE_PATH: '/opt/reestr-test/data/storage',
    IDENTITY_STORAGE_DIR: '/opt/reestr-test/data/private',
    S3_BUCKET: 'reestr-test', MEDIA_SIGNING_ENABLED: 'true',
    MEDIA_PUBLIC_ORIGIN: SANDBOX_ORIGIN, PUBLIC_API_URL: SANDBOX_ORIGIN + '/api/v1',
    IDENTITY_ENGINE_URL: 'http://127.0.0.1:8095',
    WEB_RELEASE_FILE: '/opt/reestr-test/app/web/release.json',
    TECH_VERSION_PATH: '/opt/reestr-test/app/VERSION',
    TECH_MONITOR_STATE_PATH: '/opt/reestr-test/data/monitor/state.json',
    TECH_PANEL_ENABLED: 'false', SMS_PROVIDER: 'mock', PAYMENT_PROVIDER: 'mock', ALLOW_MOCK_PROVIDERS: 'true',
  };
  for (const [key,value] of Object.entries(equal)) {
    if (env[key] !== value) throw new Error('Sandbox isolation check failed: ' + key);
  }
  for (const key of ['SMS_HTTP_URL','SMS_HTTP_TOKEN','PAYMENT_HTTP_URL','PAYMENT_HTTP_TOKEN','S3_PUBLIC_URL','S3_ENDPOINT']) {
    if (env[key]) throw new Error('Sandbox external provider must be unset: ' + key);
  }
  try {
    const db = new URL(env.DATABASE_URL ?? ''), redis = new URL(env.REDIS_URL ?? '');
    if (db.protocol !== 'postgresql:' || db.hostname !== '127.0.0.1' || db.port !== '55432' || db.pathname !== '/reestr_test' || db.username !== 'reestr_test' || !db.password || db.search) throw new Error();
    if (redis.protocol !== 'redis:' || redis.hostname !== '127.0.0.1' || redis.port !== '6381' || redis.pathname !== '/0' || !redis.password || redis.search) throw new Error();
  } catch { throw new Error('Sandbox database/cache destination is not isolated'); }
  const secrets = ['JWT_ACCESS_SECRET','JWT_REFRESH_SECRET','MEDIA_SIGNING_SECRET','STORAGE_ENCRYPTION_KEY','TECH_PANEL_ENCRYPTION_KEY'].map(key=>env[key] ?? '');
  if (secrets.some(value=>value.length<48) || new Set(secrets).size!==secrets.length) throw new Error('Sandbox requires independent strong secrets');
}
export function corsOrigins(env: NodeJS.ProcessEnv) {
  if (env.APP_ENVIRONMENT === 'sandbox') return [SANDBOX_ORIGIN];
  return ['https://ersigbo.kz','https://89-207-255-42.sslip.io',...(env.TECH_PANEL_ORIGIN?[env.TECH_PANEL_ORIGIN]:[]),...(env.NODE_ENV==='production'?[]:['http://127.0.0.1:3002','http://localhost:3001','http://localhost:3002'])];
}
