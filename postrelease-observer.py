import datetime as dt,collections,os,re,stat,subprocess,json,sys,hashlib
UTC=dt.timezone.utc
PATHS=('/var/log/nginx/access.log','/var/log/nginx/access.log.1')
TIME=re.compile(r'\[(\d{2}/[A-Za-z]{3}/\d{4}:\d{2}:\d{2}:\d{2} [+-]\d{4})\]')
REQUEST=re.compile(r'"(GET|POST|PUT|PATCH|DELETE|HEAD|OPTIONS) ([^\s"]+) HTTP/[\d.]+"\s+(\d{3})\b')
ROUTES=(
 ('draft-photo',re.compile(r'^/api/v1/inspection-drafts/[^/]+/files/')),
 ('draft',re.compile(r'^/api/v1/inspection-drafts(?:/|$)')),
 ('inspection-photo',re.compile(r'^/api/v1/inspections/[^/]+/photos(?:/|$)')),
 ('inspection-status',re.compile(r'^/api/v1/inspections/[^/]+/(?:status|submit)(?:/|$)')),
 ('inspection',re.compile(r'^/api/v1/inspections(?:/|$)')),
 ('health',re.compile(r'^/api/v1/health(?:/|$)')),
)
EXPECTED={'backend/package.json': '12a837e444b41127b2f25bac8a31ab77fe5e5e459282a8d97f68ae8af87cb3b8', 'backend/package-lock.json': '4a6ac50f88eb4cdd1289abbdda1be312a944863c86bad45a3aa111822625c136', 'backend/prisma/schema.prisma': '2faeb8e3168aff7667e39d1f5b36080258ccf8cf2aca2d644da8333a6a6575bf', 'backend/src/inspections/inspection-drafts.service.ts': 'ea131f3221ec5ff4cf100a319e5af0e24dca63f2bceb6becc595f25705766bdc'}
PAYMENT=re.compile(r'(?i)payment|billing|invoice|refund|wallet|bank|плат[её]ж|реквизит')
def marker(path):
 fd=os.open(path,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK)
 with os.fdopen(fd,'rb') as f:
  if not stat.S_ISREG(os.fstat(f.fileno()).st_mode):raise ValueError()
  sha=f.read(100).decode('ascii').strip()
  if not re.fullmatch('[a-f0-9]{40}',sha):raise ValueError()
  return sha
def run(start,finish):
 now=dt.datetime.now(UTC);before=start-dt.timedelta(minutes=5)
 counts=collections.Counter();coverage_counts=collections.Counter();oldest=None;latest=None;source_limit=False
 for p in PATHS:
  try:
   fd=os.open(p,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK)
   with os.fdopen(fd,'rb') as f:
    info=os.fstat(f.fileno())
    if not stat.S_ISREG(info.st_mode):raise ValueError()
    size=8*1024*1024;offset=max(0,info.st_size-size)
    f.seek(offset)
    if offset:f.readline(65536)
    data=f.read(size+1)
    if len(data)>size or (data and not data.endswith(b'\n')):raise ValueError()
   for raw in data.splitlines():
    line=raw.decode('utf-8','replace')
    m=TIME.search(line)
    if not m:
     source_limit=True;continue
    stamp=dt.datetime.strptime(m[1],'%d/%b/%Y:%H:%M:%S %z').astimezone(UTC)
    oldest=stamp if oldest is None else min(stamp,oldest)
    latest=stamp if latest is None else max(stamp,latest)
    if stamp<before or stamp>now:continue
    period='before' if stamp<start else 'during' if stamp<finish else 'after'
    coverage_counts[period,'timed']+=1
    if PAYMENT.search(line):
     coverage_counts[period,'excluded_payment']+=1;continue
    match=REQUEST.search(line)
    if not match:
     coverage_counts[period,'unparsed']+=1;continue
    coverage_counts[period,'parsed']+=1
    route=match[2].split('?',1)[0]
    component=next((key for key,p in ROUTES if p.search(route)),None)
    if component is None:
     coverage_counts[period,'other_route']+=1;continue
    status=int(match[3])
    code='ok' if 200<=status<300 else str(status) if status in {400,401,403,404,408,409,413,415,422,429,499,500,502,503,504} else 'other4xx' if 400<=status<500 else 'other5xx' if status>=500 else 'other'
    period='before' if stamp<start else 'during' if stamp<finish else 'after'
    counts[period,component,code]+=1
   if oldest is not None and oldest<=before:break
  except (OSError,ValueError):source_limit=True
 coverage=not source_limit and oldest is not None and oldest<=before and latest is not None and latest>=now-dt.timedelta(minutes=2)
 service=subprocess.run(['systemctl','show','reestr-backend','--property=ActiveState,NRestarts'],stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,text=True,timeout=5,check=True)
 props=dict(x.split('=',1) for x in service.stdout.splitlines() if '=' in x)
 return {'cover_rows':[list(k)+[n] for k,n in sorted(coverage_counts.items())],'checks':independent_checks(),'at':now.strftime('%Y-%m-%dT%H:%M:%SZ'),'coverage':coverage,'after_seconds':int((now-finish).total_seconds()),'backend':marker('/opt/reestr/app/VERSION'),'web':marker('/opt/reestr/app/build/web/frontend-commit.txt'),'state':props['ActiveState'],'restarts':int(props['NRestarts']),'rows':[list(k)+[n] for k,n in sorted(counts.items())]}

def sha_file(path):
 h=hashlib.sha256()
 fd=os.open(path,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK)
 with os.fdopen(fd,'rb') as f:
  if not stat.S_ISREG(os.fstat(f.fileno()).st_mode):raise ValueError()
  for b in iter(lambda:f.read(1024*1024),b''):h.update(b)
 return h.hexdigest()
def suppressed(args,timeout=20,cwd=None):
 try:
  return 'PASS' if subprocess.run(args,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,stdin=subprocess.DEVNULL,timeout=timeout,cwd=cwd).returncode==0 else 'FAIL'
 except (OSError,subprocess.SubprocessError):return 'UNAVAILABLE'
def independent_checks():
 app='/opt/reestr/app'
 db='/opt/reestr/backups/20261225T134033Z'
 backup='/opt/reestr/backups/photo-release-20261225T134042Z-d4b9cfa79a68'
 checks={}
 for service in ('nginx','reestr-admin','reestr-tech','postgresql','redis-server'):
  checks[service]=suppressed(['systemctl','is-active','--quiet',service],8)
 for p,h in EXPECTED.items():
  key={'backend/package.json':'backend_package','backend/package-lock.json':'backend_lock','backend/prisma/schema.prisma':'database_schema','backend/src/inspections/inspection-drafts.service.ts':'backend_target_source'}[p]
  try:checks[key]='PASS' if sha_file(app+'/'+p)==h else 'FAIL'
  except OSError:checks[key]='UNAVAILABLE'
 checks['database_dump_checksum']=suppressed(['sha256sum','-c','postgres.dump.sha256'],20,cwd=db)
 try:
  # Existing checkpoint manifest contains only backup metadata, never row data.
  with open(db+'/manifest.json','r',encoding='utf8') as f:m=json.load(f)
  checks['database_scope']='PASS' if m.get('scope')=='database' and m.get('createdAt')=='20261225T134033Z' and m.get('appDir')==app else 'FAIL'
 except (OSError,ValueError):checks['database_scope']='UNAVAILABLE'
 checks['database_dump_archive_list']=suppressed(['pg_restore','--list',db+'/postgres.dump'],15)
 checks['backend_rollback_checksum']=suppressed(['sha256sum','-c','backend.tar.gz.sha256'],20,cwd=backup)
 checks['backend_rollback_gzip']=suppressed(['gzip','-t',backup+'/backend.tar.gz'],20)
 checks['old_web_manifest']=suppressed(['sha256sum','-c',backup+'/old-web.sha256'],30,cwd=backup+'/web-previous')
 try:checks['old_web_marker']='PASS' if marker(backup+'/web-previous/frontend-commit.txt')=='515ddb84ad9c4c3134070dcd2c2629408892e6e0' else 'FAIL'
 except (OSError,ValueError):checks['old_web_marker']='UNAVAILABLE'
 try:
  old=backup+'/web-previous/downloads/ersi-gbo.apk';new=app+'/build/web/downloads/ersi-gbo.apk'
  checks['apk_unchanged']='PASS' if os.path.isfile(old) and os.path.isfile(new) and sha_file(old)==sha_file(new) else 'NOT_PRESENT' if not os.path.exists(old) and not os.path.exists(new) else 'FAIL'
 except OSError:checks['apk_unchanged']='UNAVAILABLE'
 try:checks['db_backup_size_bytes']=os.stat(db+'/postgres.dump').st_size
 except OSError:checks['db_backup_size_bytes']=None
 try:checks['free_bytes']=os.statvfs(app).f_bavail*os.statvfs(app).f_frsize
 except OSError:checks['free_bytes']=None
 return checks
def validate(r):
 assert set(r)=={'at','coverage','after_seconds','backend','web','state','restarts','rows','cover_rows','checks'}
 assert re.fullmatch(r'[0-9TZ:-]+',r['at']) and type(r['coverage']) is bool
 assert type(r['after_seconds']) is int and 0<=r['after_seconds']<=3600
 assert r['state'] in {'active','inactive','failed','activating','deactivating','reloading'} and type(r['restarts']) is int and 0<=r['restarts']<1000000
 assert all(re.fullmatch('[a-f0-9]{40}',r[k]) for k in ('backend','web'))
 for phase,comp,code,n in r['rows']:
  assert phase in {'before','during','after'} and comp in {k for k,_ in ROUTES} and code in {'ok','400','401','403','404','408','409','413','415','422','429','499','500','502','503','504','other4xx','other5xx','other'} and type(n) is int and 0<n<10000000
 for phase,k,n in r['cover_rows']:
  assert phase in {'before','during','after'} and k in {'timed','parsed','unparsed','excluded_payment','other_route'} and type(n) is int and 0<n<10000000
 fields={'nginx','reestr-admin','reestr-tech','postgresql','redis-server','backend_package','backend_lock','database_schema','backend_target_source','database_dump_checksum','database_scope','database_dump_archive_list','backend_rollback_checksum','backend_rollback_gzip','old_web_manifest','old_web_marker','apk_unchanged','db_backup_size_bytes','free_bytes'}
 assert set(r['checks'])==fields
 for k,v in r['checks'].items():
  if k in {'db_backup_size_bytes','free_bytes'}:assert v is None or type(v) is int and 0<=v<2**63
  else:assert v in {'PASS','FAIL','UNAVAILABLE','NOT_PRESENT'}
 return r
try:
 if sys.argv[1:]==['--validate']:print(json.dumps(validate(json.loads(sys.stdin.read(1000000))),separators=(',',':')))
 elif not sys.argv[1:]:
  start,finish=[dt.datetime.strptime(x,'%Y-%m-%dT%H:%M:%SZ').replace(tzinfo=UTC) for x in ('2026-12-25T13:40:46Z','2026-12-25T13:40:51Z')]
  print(json.dumps(validate(run(start,finish)),separators=(',',':')))
 else:raise ValueError()
except Exception:
 print('POSTCHECK_INVALID_OR_UNAVAILABLE',file=sys.stderr);sys.exit(1)
