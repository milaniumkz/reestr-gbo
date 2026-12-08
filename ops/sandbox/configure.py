#!/usr/bin/env python3
"""Render only sandbox paths and independent secrets; never source production env."""
import json,os,secrets,sys
from pathlib import Path
base=Path('/opt/reestr-test');private=base/'private';private.mkdir(mode=0o700,exist_ok=True)
origin='https://test.89-207-255-42.sslip.io'
if not (private/'backend.env').exists():
 values={
 'APP_ENVIRONMENT':'sandbox','NODE_ENV':'production','HOST':'127.0.0.1','PORT':'3102',
 'DATABASE_URL':f'postgresql://reestr_test:{secrets.token_hex(32)}@127.0.0.1:55432/reestr_test',
 'REDIS_URL':f'redis://:{secrets.token_hex(32)}@127.0.0.1:6381/0',
 'STORAGE_DRIVER':'local','LOCAL_STORAGE_PATH':str(base/'data/storage'),'S3_BUCKET':'reestr-test',
 'IDENTITY_STORAGE_DIR':str(base/'data/private'),'IDENTITY_ENGINE_URL':'http://127.0.0.1:8095',
 'MEDIA_SIGNING_ENABLED':'true','MEDIA_PUBLIC_ORIGIN':origin,'PUBLIC_API_URL':origin+'/api/v1',
 'WEB_RELEASE_FILE':str(base/'app/web/release.json'),'TECH_VERSION_PATH':str(base/'app/VERSION'),
 'TECH_MONITOR_STATE_PATH':str(base/'data/monitor/state.json'),'TECH_PANEL_ENABLED':'false',
 'SMS_PROVIDER':'mock','SMS_MOCK_CODE':'1111','PAYMENT_PROVIDER':'mock','ALLOW_MOCK_PROVIDERS':'true',
 'PHOTO_MODERATION_MODE':'auto',
 }
 for key in ['JWT_ACCESS_SECRET','JWT_REFRESH_SECRET','MEDIA_SIGNING_SECRET','STORAGE_ENCRYPTION_KEY','TECH_PANEL_ENCRYPTION_KEY']:values[key]=secrets.token_hex(32)
 (private/'backend.env').write_text(''.join(f'{k}={v}\n' for k,v in values.items()));os.chmod(private/'backend.env',0o600)
else:values=dict(line.split('=',1) for line in (private/'backend.env').read_text().splitlines() if '=' in line)
from urllib.parse import urlparse
assert values.get('APP_ENVIRONMENT')=='sandbox'
pg=urlparse(values['DATABASE_URL']);redis=urlparse(values['REDIS_URL'])
assert pg.hostname=='127.0.0.1' and pg.port==55432 and pg.path=='/reestr_test'
# PostgreSQL superuser credentials are separate from the application role.
if not (private/'postgres.env').exists():
 (private/'postgres.env').write_text('POSTGRES_USER=postgres\nPOSTGRES_DB=postgres\nPOSTGRES_PASSWORD='+secrets.token_hex(32)+'\n');os.chmod(private/'postgres.env',0o600)
(private/'init.sql').write_text("SELECT 'CREATE ROLE reestr_test LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE PASSWORD ''"+pg.password+"''' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname='reestr_test')\\gexec\nSELECT 'CREATE DATABASE reestr_test OWNER reestr_test' WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname='reestr_test')\\gexec\n")
os.chmod(private/'init.sql',0o600)
redisconf=base/'data/redis/redis.conf'
redisconf.write_text(f'bind 0.0.0.0\nport 6379\nprotected-mode yes\nrequirepass {redis.password}\nappendonly yes\ndir /data\nmaxmemory 24mb\nmaxmemory-policy noeviction\n')
os.chmod(redisconf,0o640)
