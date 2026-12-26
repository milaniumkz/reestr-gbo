import collections as C, datetime as D, gzip, hashlib,hmac,json,os,re,stat,sys
UTC=D.timezone.utc
START=D.datetime(2026,12,25,5,0,tzinfo=UTC); END=D.datetime(2026,12,25,13,0,tzinfo=UTC)
SCAN_START=START-D.timedelta(minutes=5); SCAN_END=END+D.timedelta(minutes=5)
CAP=16*1024*1024
TIME=re.compile(r'\[(\d{2}/[A-Za-z]{3}/\d{4}:\d{2}:\d{2}:\d{2} [+-]\d{4})\]')
REQUEST=re.compile(r'"(GET|POST|PUT|PATCH|DELETE|HEAD|OPTIONS) ([^\s"]+) HTTP/[\d.]+"\s+(\d{3})\b')
COMBINED=re.compile(r'^([^\s]+)\s+[^\s]+\s+[^\s]+\s+\[[^\]]+\]\s+"(?:GET|POST|PUT|PATCH|DELETE|HEAD|OPTIONS) [^\s"]+ HTTP/[\d.]+"\s+\d{3}\s+\d+\s+"[^"]*"\s+"([^"]*)"')
PAYMENT=re.compile(r'(?i)\b(payment[s]?|billing|invoice[s]?|refund[s]?|transaction[s]?|bank|wallet)\b|плат[её]ж|реквизит')
METHODS={'GET','POST','PUT','PATCH','DELETE','HEAD','OPTIONS'}
ROUTES={'inspection-list','inspection-record','inspection-readiness','inspection-certificate-availability','inspection-location-resolve','inspection-draft-save','inspection-other','role-routing','draft-list','draft-record','draft-claim','draft-heartbeat','draft-release','draft-attach','draft-other','draft-photo','inspection-photo','photo-other','auth-refresh','auth-login','auth-me','auth-logout','other'}
CATEGORIES={'inspections','drafts','photos','role_routing','auth','other'}
REASONS={'session_revoked','session_expired','account_blocked','password_change_required','session_version_changed','credentials_invalid','login_locked'}
def classify(p):
 if p.rstrip('/')=='/api/v1/auth/refresh':return 'auth','auth-refresh'
 if p.rstrip('/')=='/api/v1/auth/login':return 'auth','auth-login'
 if p.rstrip('/')=='/api/v1/auth/me':return 'auth','auth-me'
 if p.rstrip('/')=='/api/v1/auth/logout':return 'auth','auth-logout'
 if re.search(r'/(?:photos|photo-moderation)(?:/|$)|/files/',p):
  if '/inspection-drafts/' in p and '/files/' in p:return 'photos','draft-photo'
  if re.search(r'/inspections/[^/]+/photos(?:/|$)',p):return 'photos','inspection-photo'
  return 'photos','photo-other'
 if re.search(r'/inspection-drafts(?:/|$)',p):
  if re.fullmatch(r'/api/v1/inspection-drafts/?',p):return 'drafts','draft-list'
  if re.fullmatch(r'/api/v1/inspection-drafts/[^/]+/?',p):return 'drafts','draft-record'
  if re.fullmatch(r'/api/v1/inspection-drafts/[^/]+/(claim|heartbeat|release)/?',p):return 'drafts','draft-'+p.rstrip('/').rsplit('/',1)[1]
  if re.fullmatch(r'/api/v1/inspection-drafts/[^/]+/attach/[^/]+/?',p):return 'drafts','draft-attach'
  return 'drafts','draft-other'
 if re.search(r'/inspections/[^/]+/(?:submit|approve|reject|status|review-data|admin-data|quality-review(?:/|$)|quality(?:/|$))|/quality(?:/|$)',p):return 'role_routing','role-routing'
 if re.search(r'/inspections(?:/|$)',p):
  if re.fullmatch(r'/api/v1/inspections/?',p):return 'inspections','inspection-list'
  if re.fullmatch(r'/api/v1/inspections/(?:[^/]+/)?location/resolve/?',p):return 'inspections','inspection-location-resolve'
  if p.rstrip('/')=='/api/v1/inspections/draft-save':return 'inspections','inspection-draft-save'
  if re.fullmatch(r'/api/v1/inspections/certificate-number/[^/]+/availability/?',p):return 'inspections','inspection-certificate-availability'
  if re.fullmatch(r'/api/v1/inspections/[^/]+/readiness/?',p):return 'inspections','inspection-readiness'
  if re.fullmatch(r'/api/v1/inspections/[^/]+/?',p):return 'inspections','inspection-record'
  return 'inspections','inspection-other'
 return 'other','other'
def stamp(s):
 m=TIME.search(s)
 if m:
  try:return D.datetime.strptime(m[1],'%d/%b/%Y:%H:%M:%S %z').astimezone(UTC)
  except ValueError:return None
def marker(p):
 with os.fdopen(os.open(p,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK),'rb') as f:
  if not stat.S_ISREG(os.fstat(f.fileno()).st_mode):raise ValueError()
  s=f.read(100).decode('ascii').strip()
  if not re.fullmatch('[a-f0-9]{40}',s):raise ValueError()
  return s
def lines_for(p):
 with os.fdopen(os.open(p,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK),'rb') as f:
  st=os.fstat(f.fileno())
  if not stat.S_ISREG(st.st_mode):raise ValueError()
  if p.endswith('.gz'):
   with gzip.GzipFile(fileobj=f) as g:b=g.read(CAP+1)
   if len(b)>CAP:raise ValueError()
  else:
   offset=max(0,st.st_size-CAP)
   f.seek(offset)
   if offset:
    if not f.readline(65536).endswith(b'\n'):raise ValueError()
   b=f.read(CAP+1)
   if len(b)>CAP:raise ValueError()
  if b and not b.endswith(b'\n'):raise ValueError()
  return (st.st_dev,st.st_ino),b.splitlines()
def h(key,data):return hmac.new(key,data.encode(),hashlib.sha256).digest()
def success(c):return 200<=c<300 or c==304
def scan(lines):
 key=os.urandom(32);cover=C.Counter();rows=C.Counter();auth=C.Counter();lineage=C.Counter();events=[];earliest=None;latest=None
 for raw in lines:
  line=raw.decode('utf-8','replace')
  t=stamp(line)
  if t is None:cover['untimed']+=1;continue
  earliest=t if earliest is None else min(t,earliest); latest=t if latest is None else max(t,latest)
  if not SCAN_START<=t<SCAN_END:continue
  cover['window']+=1
  # Match approved daily collector exclusion exactly.
  if PAYMENT.search(line):cover['excluded_payment']+=1;continue
  m=REQUEST.search(line)
  if not m:cover['unparsed']+=1;continue
  cover['parsed']+=1
  method,target,status=m.groups();code=int(status)
  category,route=classify(target.split('?',1)[0])
  if category=='other':cover['other_route']+=1;continue
  if START<=t<END:
   if code==401:rows[category,method,route,t.hour]+=1
   if category=='auth':auth[method,route,code]+=1
  g=COMBINED.match(line)
  client=h(key,g[1]+'\0'+g[2]) if g and g[2]!='-' else None
  if client is None:cover['no_client_alias']+=1
  events.append((t,category,method,route,code,client,h(key,target)))
 for t,category,method,route,code,client,target in events:
  if not START<=t<END or category not in {'inspections','drafts','photos','role_routing'} or code!=401:continue
  lineage[category,'total']+=1
  if client is None:lineage[category,'no_alias']+=1;continue
  same=[(dt,ca,m,r,c,a) for dt,ca,m,r,c,cl,a in events if cl==client and t<dt<=t+D.timedelta(minutes=5)]
  # Same second is not ordered by available timestamp; count separately, not strong recovery.
  same_sec=[(ca,m,r,c,a) for dt,ca,m,r,c,cl,a in events if cl==client and dt==t]
  if any(ca=='auth' and r=='auth-refresh' and m=='POST' and success(c) for _,ca,m,r,c,_ in same):lineage[category,'later_refresh_ok']+=1
  if any(ca=='auth' and r=='auth-refresh' and m=='POST' and c==401 for _,ca,m,r,c,_ in same):lineage[category,'later_refresh_401']+=1
  if any(ca=='auth' and r=='auth-login' and m=='POST' and success(c) for _,ca,m,r,c,_ in same):lineage[category,'later_login_ok']+=1
  if any(ca=='auth' and r=='auth-refresh' and m=='POST' and success(c) for ca,m,r,c,_ in same_sec):lineage[category,'same_second_refresh_ok']+=1
  if any(ca=='auth' and r=='auth-refresh' and m=='POST' and success(c) for _,ca,m,r,c,_ in same) or any(ca=='auth' and r=='auth-refresh' and m=='POST' and success(c) for ca,m,r,c,_ in same_sec):lineage[category,'refresh_nearby_including_same_second']+=1
  if any(a==target and m==method and 200<=c<300 for _,ca,m,r,c,a in same):lineage[category,'later_exact_2xx']+=1
  if any(a==target and m==method and c==304 for _,ca,m,r,c,a in same):lineage[category,'later_exact_304']+=1
  if any(a==target and m==method and 200<=c<300 for _,m,_,c,a in same_sec):lineage[category,'same_second_exact_2xx']+=1
  if any(a==target and m==method and c==304 for _,m,_,c,a in same_sec):lineage[category,'same_second_exact_304']+=1
  matching=[dt for dt,ca,m,r,c,a in same if a==target and m==method and success(c)]
  if matching:
   lineage[category,'later_exact_request_ok']+=1
   if any(ca=='auth' and r=='auth-refresh' and m=='POST' and success(c) and dt<min(matching) for dt,ca,m,r,c,_ in same):lineage[category,'refresh_then_exact_ok']+=1
  else:lineage[category,'no_later_exact_ok']+=1
  if any(a==target and m==method and success(c) for _,m,_,c,a in same_sec):lineage[category,'same_second_exact_ok']+=1
  if any(a==target and m==method and c==401 for _,ca,m,r,c,a in same):lineage[category,'later_exact_401']+=1
 return rows,auth,lineage,cover,earliest,latest
# Backend emits reasonCode to the TechnicalEvent ledger, not necessarily stdout.
# Search existing fixed backend log files only for structured, timestamped, status-401 records.
# Never open or query a production database or return a raw row.
def reason_scan(lines):
 c=C.Counter()
 for raw in lines:
  s=raw.decode('utf-8','replace')
  if PAYMENT.search(s):continue
  try:o=json.loads(s)
  except (ValueError,TypeError):continue
  if type(o) is not dict:continue
  v=o.get('timestamp') or o.get('time') or o.get('ts')
  try:
   if type(v) is not str:continue
   t=D.datetime.fromisoformat(v.replace('Z','+00:00'))
   if t.tzinfo is None or not START<=t.astimezone(UTC)<END:continue
  except ValueError:continue
  d=o.get('details')
  if not isinstance(d,dict):continue
  status=d.get('statusCode')
  if status!=401:continue
  cat,route=classify(str(d.get('route','')))
  if cat not in {'inspections','drafts','photos','role_routing'}:continue
  reason=d.get('reasonCode');c[reason if isinstance(reason,str) and reason in REASONS else 'unknown']+=1
 return c
def run():
 lines=[];sources=0;seen=set();read_limited=0;missing=0
 for p in ('/var/log/nginx/access.log','/var/log/nginx/access.log.1','/var/log/nginx/access.log.2.gz'):
  try:
   i,data=lines_for(p)
   if i in seen:continue
   seen.add(i);sources+=1;lines.extend(data)
   *_,old,new=scan(lines)
   if old and old<=SCAN_START and new and new>=SCAN_END:break
  except FileNotFoundError:missing+=1
  except (OSError,ValueError,EOFError):read_limited+=1
 rows,auth,lineage,cover,old,new=scan(lines)
 coverage=bool(not read_limited and old and old<=SCAN_START and new and new>=SCAN_END)
 reason=C.Counter();backend_sources=0;backend_limited=0
 for p in ('/var/log/reestr/backend.log','/var/log/reestr/backend-error.log'):
  for suff in ('','.1','.2.gz'):
   try:
    i,data=lines_for(p+suff)
    if i in seen:continue
    seen.add(i);backend_sources+=1;reason.update(reason_scan(data))
   except FileNotFoundError:continue
   except (OSError,ValueError,EOFError):backend_limited+=1
 return dict(at=D.datetime.now(UTC).strftime('%Y-%m-%dT%H:%M:%SZ'),boundary_coverage=coverage,sources=sources,read_limited=read_limited,missing=missing,backend_sources=backend_sources,backend_limited=backend_limited,backend=marker('/opt/reestr/app/VERSION'),web=marker('/opt/reestr/app/build/web/frontend-commit.txt'),counts=[list(k)+[v] for k,v in sorted(rows.items())],auth=[list(k)+[v] for k,v in sorted(auth.items())],lineage=[list(k)+[v] for k,v in sorted(lineage.items())],cover=dict(cover),reasons=dict(reason))
def validate(r):
 assert set(r)=={'at','boundary_coverage','sources','read_limited','missing','backend_sources','backend_limited','backend','web','counts','auth','lineage','cover','reasons'}
 assert re.fullmatch(r'\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ',r['at'])
 assert type(r['boundary_coverage']) is bool
 assert all(type(r[x]) is int and 0<=r[x]<=6 for x in ('sources','read_limited','missing','backend_sources','backend_limited'))
 assert all(re.fullmatch('[a-f0-9]{40}',r[x]) for x in ('backend','web'))
 for ca,m,ro,hr,n in r['counts']:assert ca in CATEGORIES and m in METHODS and ro in ROUTES and type(hr) is int and 5<=hr<13 and type(n) is int and 0<n<1000000
 for m,ro,s,n in r['auth']:assert m in METHODS and ro.startswith('auth-') and ro in ROUTES and type(s) is int and 100<=s<=599 and type(n) is int and 0<n<1000000
 for ca,tag,n in r['lineage']:
  assert ca in CATEGORIES and tag in {'total','no_alias','later_refresh_ok','later_refresh_401','later_login_ok','same_second_refresh_ok','later_exact_request_ok','refresh_then_exact_ok','no_later_exact_ok','same_second_exact_ok','later_exact_401','refresh_nearby_including_same_second','later_exact_2xx','later_exact_304','same_second_exact_2xx','same_second_exact_304'} and type(n) is int and 0<n<1000000
 assert set(r['cover'])<={'untimed','window','excluded_payment','unparsed','parsed','other_route','no_client_alias'}
 assert set(r['reasons'])<=REASONS|{'unknown'}
 assert all(type(v) is int and 0<=v<1000000 for v in list(r['cover'].values())+list(r['reasons'].values()))
 assert r['cover'].get('window',0)==sum(r['cover'].get(x,0) for x in ('excluded_payment','unparsed','parsed'))
 return r
def selftest():
 def l(t,m,p,c,ua='TEST-PRIVATE-UA',ip='192.0.2.5'):return f'{ip} - - [25/Dec/2026:05:00:{t:02} +0000] "{m} {p} HTTP/1.1" {c} 10 "-" "{ua}"'.encode()
 target='/api/v1/inspections/certificate-number/PRIVATE-NO/availability?other=PRIVATE-VAL'
 rows,auth,lin,cover,*_=scan([l(1,'GET',target,401),l(2,'POST','/api/v1/auth/refresh',201),l(3,'GET',target,200),l(4,'GET','/api/v1/inspections',401,'OTHER'),l(5,'GET','/api/v1/inspections',304),l(6,'GET','/api/v1/inspection-drafts/private/files/a',401),l(7,'GET','/api/v1/inspection-drafts/private/files/a',200)])
 assert rows['inspections','GET','inspection-certificate-availability',5]==1 and lin['inspections','refresh_then_exact_ok']==1 and lin['inspections','no_later_exact_ok']==1 and lin['photos','later_exact_request_ok']==1
 assert all(x not in repr((rows,auth,lin,cover)) for x in ('PRIVATE-NO','PRIVATE-VAL','TEST-PRIVATE','192.0.2.5'))
 assert reason_scan([b'{"time":"2026-12-25T05:01:00Z","details":{"route":"/api/v1/inspections","statusCode":401,"reasonCode":"session_revoked"}}'])=={'session_revoked':1}
 print('Synthetic route/status/alias separation and safe reason tests PASS')
try:
 if sys.argv[1:]==['--selftest']:selftest()
 elif sys.argv[1:]==['--validate']:print(json.dumps(validate(json.loads(sys.stdin.read(1000000))),separators=(',',':')))
 elif not sys.argv[1:]:print(json.dumps(validate(run()),separators=(',',':')))
 else:raise ValueError()
except Exception:
 print('AUTH401_INVALID_OR_UNAVAILABLE',file=sys.stderr);sys.exit(1)
