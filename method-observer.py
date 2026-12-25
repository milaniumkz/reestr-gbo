import datetime as dt,collections,os,re,stat,subprocess,json,sys,hashlib,hmac
UTC=dt.timezone.utc
START=dt.datetime(2026,12,25,13,40,51,tzinfo=UTC)
PATHS=('/var/log/nginx/access.log','/var/log/nginx/access.log.1')
TIME=re.compile(r'\[(\d{2}/[A-Za-z]{3}/\d{4}:\d{2}:\d{2}:\d{2} [+-]\d{4})\]')
REQUEST=re.compile(r'"(GET|POST|PUT|PATCH|DELETE|HEAD|OPTIONS) ([^\s"]+) HTTP/[\d.]+"\s+(\d{3})\b')
DRAFT=re.compile(r'^/api/v1/inspection-drafts(?:/([^/]+)(?:/(.*))?)?/?$')
INS=re.compile(r'^/api/v1/inspections(?:/([^/]+)(?:/(.*))?)?/?$')
UUID=re.compile(r'^[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$')
PAYMENT=re.compile(r'(?i)\b(payment[s]?|billing|invoice[s]?|refund[s]?|transaction[s]?|bank|wallet)\b|плат[её]ж|реквизит')
METHODS={'GET','POST','PUT','PATCH','DELETE','HEAD','OPTIONS'}
ROUTES={'draft-photo','draft-list','draft-record','draft-attach','draft-claim','draft-heartbeat','draft-release','draft-other','inspection-list','inspection-record','inspection-status','inspection-submit','inspection-photo','inspection-other','inspection-draft-save','photo-moderation','health'}
def classify(path):
 q=DRAFT.fullmatch(path)
 if q:
  i,tail=q.groups(); tail=(tail or '').strip('/')
  if not i:return 'draft-list',None,None
  if not tail:return 'draft-record',i,None
  if tail.startswith('files/') and '/' not in tail[6:] and tail[6:]:return 'draft-photo',i,tail[6:]
  if tail.startswith('attach/'):return 'draft-attach',i,None
  if tail in {'claim','heartbeat','release'}:return 'draft-'+tail,i,None
  return 'draft-other',i,None
 if path.startswith('/api/v1/inspections/photo-moderation/'):return 'photo-moderation',None,None
 if path.rstrip('/')=='/api/v1/inspections/draft-save':return 'inspection-draft-save',None,None
 q=INS.fullmatch(path)
 if q:
  i,tail=q.groups();tail=(tail or '').strip('/')
  if not i:return 'inspection-list',None,None
  if not tail:return 'inspection-record',i,None
  if tail in {'status','submit'}:return 'inspection-'+tail,i,None
  if tail=='photos' or tail.startswith('photos/'):return 'inspection-photo',i,None
  return 'inspection-other',i,None
 if path.rstrip('/')=='/api/v1/health':return 'health',None,None
 return None,None,None
def alias(key,v):return hmac.new(key,v.encode(),hashlib.sha256).digest()
def scan(lines,now):
 rows=collections.Counter();cover=collections.Counter();events=[];key=os.urandom(32);oldest=None;latest=None
 for raw in lines:
  line=raw.decode('utf-8','replace')
  m=TIME.search(line)
  if not m:cover['untimed']+=1;continue
  stamp=dt.datetime.strptime(m[1],'%d/%b/%Y:%H:%M:%S %z').astimezone(UTC)
  oldest=stamp if oldest is None else min(oldest,stamp);latest=stamp if latest is None else max(latest,stamp)
  if not START<=stamp<=now:continue
  cover['timed']+=1
  match=REQUEST.search(line)
  if not match:cover['unparsed']+=1;continue
  method,path,status=match.groups()
  path=path.split('?',1)[0]
  if PAYMENT.search(path):cover['excluded_payment']+=1;continue
  cover['parsed']+=1
  route,i,slot=classify(path)
  if route is None:cover['other_route']+=1;continue
  code=int(status)
  rows[method,route,code]+=1
  if i and UUID.fullmatch(i):
   events.append((stamp,method,route,code,alias(key,i.lower()),alias(key,slot) if slot else None))
  elif code in {408,409} or 500<=code<=599:cover['unlinked_errors']+=1
 groups={}
 for stamp,method,route,code,i,slot in events:
  if code in {408,409} or 500<=code<=599:
   if route=='draft-photo' and slot:groups.setdefault(('photo-slot',i,slot),[]).append(stamp)
   elif route.startswith('draft-'):groups.setdefault(('draft',i,None),[]).append(stamp)
   else:groups.setdefault(('inspection',i,None),[]).append(stamp)
 lineage=collections.Counter()
 for (kind,i,slot),times in groups.items():
  lineage[kind,'affected']+=1
  lineage[kind,'multiple_failed' if len(times)>1 else 'single_failed']+=1
  exact=[(m,r) for s,m,r,c,a,b in events if a==i and s>max(times) and 200<=c<300 and (not slot or slot==b)]
  later=[(m,r) for s,m,r,c,a,b in events if a==i and s>max(times) and 200<=c<300]
  for m,r,tag in [('POST','draft-photo','later_upload_ok'),('GET','draft-photo','later_read_ok')]:
   if (m,r) in exact:lineage[kind,tag]+=1
  for m,r,tag in [('PUT','draft-record','later_save_ok'),('GET','draft-record','later_detail_ok'),('POST','draft-attach','later_attach_ok'),('DELETE','draft-record','later_delete_ok'),('PATCH','inspection-status','later_status_ok_same_id'),('POST','inspection-submit','later_submit_ok_same_id')]:
   if (m,r) in later:lineage[kind,tag]+=1
  if kind=='photo-slot' and ('POST','draft-photo') not in exact and ('GET','draft-photo') not in exact:lineage[kind,'no_later_slot_success']+=1
 return rows,cover,lineage,oldest,latest
def marker(path):
 with os.fdopen(os.open(path,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK),'rb') as f:
  if not stat.S_ISREG(os.fstat(f.fileno()).st_mode):raise ValueError()
  s=f.read(100).decode('ascii').strip()
  if not re.fullmatch('[a-f0-9]{40}',s):raise ValueError()
  return s
def run():
 now=dt.datetime.now(UTC);lines=[];seen=set();limits=False
 for p in PATHS:
  try:
   with os.fdopen(os.open(p,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK),'rb') as f:
    st=os.fstat(f.fileno())
    if not stat.S_ISREG(st.st_mode):raise ValueError()
    inode=(st.st_dev,st.st_ino)
    if inode in seen:continue
    seen.add(inode);cap=16*1024*1024;offset=max(0,st.st_size-cap)
    f.seek(offset)
    if offset:f.readline(65536)
    data=f.read(cap+1)
    if len(data)>cap or (data and not data.endswith(b'\n')):raise ValueError()
    lines.extend(data.splitlines())
   rows,cover,lineage,oldest,latest=scan(lines,now)
   if oldest is not None and oldest<=START:break
  except (OSError,ValueError):limits=True
 rows,cover,lineage,oldest,latest=scan(lines,now)
 # Do not assert complete parsing for malformed lines or late/rotated sources.
 coverage=not limits and cover['untimed']==cover['unparsed']==0 and oldest is not None and oldest<=START and latest is not None and latest>=now-dt.timedelta(minutes=2)
 return dict(at=now.strftime('%Y-%m-%dT%H:%M:%SZ'),coverage=coverage,span_seconds=int((now-START).total_seconds()),backend=marker('/opt/reestr/app/VERSION'),web=marker('/opt/reestr/app/build/web/frontend-commit.txt'),rows=[list(k)+[n] for k,n in sorted(rows.items())],lineage=[list(k)+[n] for k,n in sorted(lineage.items())],cover=dict(cover),latest_age_seconds=int((now-latest).total_seconds()) if latest else None,source_count=len(seen))
def validate(r):
 assert set(r)=={'at','coverage','span_seconds','backend','web','rows','lineage','cover','latest_age_seconds','source_count'}
 assert re.fullmatch(r'\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ',r['at'])
 assert type(r['coverage']) is bool and type(r['span_seconds']) is int and 0<=r['span_seconds']<=14400
 assert all(re.fullmatch('[a-f0-9]{40}',r[k]) for k in ('backend','web'))
 assert type(r['source_count']) is int and 0<=r['source_count']<=2
 assert r['latest_age_seconds'] is None or type(r['latest_age_seconds']) is int and -60<=r['latest_age_seconds']<=14400
 assert set(r['cover'])<={'untimed','unparsed','timed','excluded_payment','parsed','other_route','unlinked_errors'}
 assert all(type(n) is int and 0<=n<1000000 for n in r['cover'].values())
 for m,route,c,n in r['rows']:assert m in METHODS and route in ROUTES and type(c) is int and 100<=c<=599 and type(n) is int and 0<n<1000000
 for kind,tag,n in r['lineage']:
  assert kind in {'draft','photo-slot','inspection'} and tag in {'affected','multiple_failed','single_failed','later_upload_ok','later_read_ok','later_save_ok','later_detail_ok','later_attach_ok','later_delete_ok','later_status_ok_same_id','later_submit_ok_same_id','no_later_slot_success'} and type(n) is int and 0<n<1000000
 assert sum(x[-1] for x in r['rows'])+r['cover'].get('other_route',0)==r['cover'].get('parsed',0)
 assert r['cover'].get('timed',0)==sum(r['cover'].get(k,0) for k in ('parsed','unparsed','excluded_payment'))
 return r
def selftest():
 i='12345678-1234-1234-1234-123456789abc'
 def l(t,m,p,c):return f'PRIVATE [25/Dec/2026:13:41:{t:02} +0000] "{m} {p}?SECRET=1 HTTP/1.1" {c} 0'.encode()
 path='/api/v1/inspection-drafts/'+i
 lines=[l(1,'POST',path+'/files/a',408),l(2,'GET',path+'/files/a',200),l(3,'POST',path+'/files/b',200),l(4,'PUT',path,409),l(5,'PUT',path,200),l(6,'POST',path+'/attach/'+i,201),l(7,'PATCH','/api/v1/inspections/'+i+'/status',200)]
 rows,cover,g,*_=scan(lines,START+dt.timedelta(minutes=2))
 assert rows['GET','draft-photo',200]==1 and rows['POST','draft-photo',200]==1
 assert g['photo-slot','later_read_ok']==1 and g['photo-slot','later_upload_ok']==0 and g['draft','later_save_ok']==1 and g['photo-slot','later_status_ok_same_id']==1
 assert i not in repr((rows,cover,g)) and 'SECRET' not in repr((rows,cover,g))
 print('synthetic method/slot lineage tests PASS')
try:
 if sys.argv[1:]==['--validate']:print(json.dumps(validate(json.loads(sys.stdin.read(1000000))),separators=(',',':')))
 elif sys.argv[1:]==['--selftest']:selftest()
 elif not sys.argv[1:]:print(json.dumps(validate(run()),separators=(',',':')))
 else:raise ValueError()
except Exception:
 print('POSTCHECK_INVALID_OR_UNAVAILABLE',file=sys.stderr);sys.exit(1)
