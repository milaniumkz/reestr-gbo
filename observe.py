#!/usr/bin/env python3
# Read bounded, fixed NGINX access sources only; no DB/media/body/config access.
import collections,datetime as dt,gzip,hashlib,hmac,json,os,re,stat,sys
UTC=dt.timezone.utc
START=dt.datetime(2026,12,30,3,22,42,tzinfo=UTC)
PUBLICATION=dt.datetime(2026,12,29,14,4,44,tzinfo=UTC)
MORNING=dt.datetime(2026,12,31,3,22,42,tzinfo=UTC)
PATHS=('/var/log/nginx/access.log','/var/log/nginx/access.log.1','/var/log/nginx/access.log.2.gz')
CAP=32*1024*1024
TIME=re.compile(r'\[(\d{2}/[A-Za-z]{3}/\d{4}:\d{2}:\d{2}:\d{2} [+-]\d{4})\]')
REQ=re.compile(r'"(GET|POST|PUT|PATCH|DELETE|HEAD|OPTIONS) ([^\s"]+) HTTP/[\d.]+"\s+(\d{3})\b')
PHOTO=re.compile(r'/(?:photos|photo-moderation)(?:/|$)|/files/')
PAYMENT=re.compile(r'(?i)\b(payment[s]?|billing|invoice[s]?|refund[s]?|transaction[s]?|bank|wallet)\b|плат[её]ж|реквизит')
UUID=re.compile(r'^[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$')
DRAFT=re.compile(r'^/api/v1/inspection-drafts(?:/([^/]+)(?:/(.*))?)?/?$')
INS=re.compile(r'^/api/v1/inspections(?:/([^/]+)(?:/(.*))?)?/?$')
METHODS={'GET','POST','PUT','PATCH','DELETE','HEAD','OPTIONS'}
ROUTES={'draft-photo','draft-list','draft-record','draft-attach','draft-claim','draft-heartbeat','draft-release','draft-other','inspection-list','inspection-record','inspection-status','inspection-submit','inspection-photo-list','inspection-photo-rotate','inspection-photo-other','inspection-other','inspection-draft-save','photo-moderation-check','photo-moderation-status','photo-moderation-other','other-api-photo','non-api-photo','non-api-photo-storage','non-api-photo-admin','non-api-photo-technical','non-api-photo-assets','non-api-photo-cms','non-api-photo-root','other'}
TARGET={'previous-12h','today-05h'}
PHASE={'before','release-second','after-before-morning','after-morning'}
def route(path):
    if path.rstrip('/')=='/api/v1/inspections/photo-moderation/check':return 'photo-moderation-check',None,None
    if path.rstrip('/')=='/api/v1/inspections/photo-moderation/status':return 'photo-moderation-status',None,None
    if path.startswith('/api/v1/inspections/photo-moderation/'):return 'photo-moderation-other',None,None
    if path.rstrip('/')=='/api/v1/inspections/draft-save':return 'inspection-draft-save',None,None
    q=DRAFT.fullmatch(path)
    if q:
        i,t=q.groups();t=(t or '').strip('/')
        if not i:return 'draft-list',None,None
        if not t:return 'draft-record',i,None
        if t.startswith('files/') and '/' not in t[6:] and t[6:]:return 'draft-photo',i,t[6:]
        if t.startswith('attach/'):return 'draft-attach',i,None
        if t in ('claim','heartbeat','release'):return 'draft-'+t,i,None
        if PHOTO.search(path):return 'other-api-photo',i,None
        return 'draft-other',i,None
    q=INS.fullmatch(path)
    if q:
        i,t=q.groups();t=(t or '').strip('/')
        if not i:return 'inspection-list',None,None
        if not t:return 'inspection-record',i,None
        if t in ('status','submit'):return 'inspection-'+t,i,None
        if t=='photos':return 'inspection-photo-list',i,None
        if t.startswith('photos/') and t.endswith('/rotate'):return 'inspection-photo-rotate',i,t[7:-7]
        if t.startswith('photos/'):return 'inspection-photo-other',i,None
        if PHOTO.search(path):return 'other-api-photo',i,None
        return 'inspection-other',i,None
    if PHOTO.search(path):
        if path.startswith('/api/'):return 'other-api-photo',None,None
        # Only fixed source-defined/static categories, never a path or arbitrary segment.
        for prefix,tag in (('/storage/','storage'),('/admin/','admin'),('/technical/','technical'),('/assets/','assets'),('/wp-content/','cms'),('/wp-includes/','cms'),('/photos/','root'),('/files/','root')):
            if path.startswith(prefix):return 'non-api-photo-'+tag,None,None
        return 'non-api-photo',None,None
    return 'other',None,None
def phase(s):return 'before' if s<PUBLICATION else 'release-second' if s==PUBLICATION else 'after-before-morning' if s<=MORNING else 'after-morning'
def target(s,c):
    if c==409 and s.date()==START.date() and s.hour==7:return 'previous-12h'
    if c==404 and s.date()==MORNING.date() and s.hour==0:return 'today-05h'
    return None
def tm(s):return s.strftime('%Y-%m-%dT%H:%MZ')
def marker(path):
    with os.fdopen(os.open(path,os.O_RDONLY|os.O_NONBLOCK|os.O_NOFOLLOW),'rb') as f:
        if not stat.S_ISREG(os.fstat(f.fileno()).st_mode):raise ValueError()
        x=f.read(100).decode('ascii').strip()
        if not re.fullmatch(r'[0-9a-f]{40}',x):raise ValueError()
        return x
def scan(lines,now):
    key=os.urandom(32)
    def alias(v):return hmac.new(key,v.encode(),hashlib.sha256).digest()
    cnt=collections.Counter(); photos=collections.Counter(); errors=collections.Counter(); relations=collections.Counter(); events=[]; incidents=[]
    oldest=latest=None
    for raw in lines:
        if len(raw)>65536:cnt['overlong']+=1;continue
        line=raw.decode('utf-8','replace')
        t=TIME.search(line)
        if not t:cnt['untimed']+=1;continue
        s=dt.datetime.strptime(t[1],'%d/%b/%Y:%H:%M:%S %z').astimezone(UTC)
        if oldest is None or s<oldest:oldest=s
        if latest is None or s>latest:latest=s
        if not START<=s<=now:continue
        cnt['window']+=1
        if PAYMENT.search(line):cnt['excluded_payment']+=1;continue
        m=REQ.search(line)
        if not m:
            cnt['unparsed']+=1
            if PHOTO.search(line):cnt['unparsed_photo_hint']+=1
            continue
        method,p,status=m.groups();p=p.split('?',1)[0];code=int(status)
        cnt['parsed']+=1
        r,i,slot=route(p)
        isphoto=bool(PHOTO.search(p))
        aid=alias(i.lower()) if i and UUID.fullmatch(i) else None
        # Exact normalized path HMAC used for matching only. Alias never leaves process.
        ap=alias(p) if isphoto else None
        if isphoto:photos[phase(s),method,r,code]+=1
        if aid is not None or ap is not None:events.append((s,method,r,code,aid,ap))
        k=target(s,code) if isphoto else None
        if k:
            errors[k,phase(s),tm(s),method,r,code]+=1
            incidents.append((k,s,method,r,code,aid,ap))
    # Distinct path/ID counts are aggregate, not unique users.
    unique_paths=collections.defaultdict(set);unique_ids=collections.defaultdict(set)
    for k,s,method,r,code,aid,ap in incidents:
        if ap:unique_paths[k,method,r,code].add(ap)
        if aid:unique_ids[k,method,r,code].add(aid)
    for k,v in unique_paths.items():relations[k+('distinct_paths',)]=len(v)
    for k,v in unique_ids.items():relations[k+('distinct_ids',)]=len(v)
    for k,s,method,r,code,aid,ap in incidents:
        relations[k,method,r,code,'requests']+=1
        previous=[(m,rr,c) for t,m,rr,c,a,p in events if t<s and ap and p==ap]
        later=[(m,rr,c) for t,m,rr,c,a,p in events if t>s and ap and p==ap]
        for label,seq in [('prior',previous),('later',later)]:
            for meth,tag in [('GET','get_2xx'),('POST','post_2xx')]:
                if any(m==meth and 200<=c<300 for m,rr,c in seq):relations[k,method,r,code,label+'_exact_path_'+tag]+=1
            if any(m==method and 200<=c<300 for m,rr,c in seq):relations[k,method,r,code,label+'_same_method_2xx']+=1
        if not any(200<=c<300 for m,rr,c in later):relations[k,method,r,code,'no_later_exact_path_2xx']+=1
        if aid:
            relations[k,method,r,code,'id_linkable']+=1
            for label,seq in [('prior',[(m,rr,c) for t,m,rr,c,a,p in events if t<s and a==aid]),('later',[(m,rr,c) for t,m,rr,c,a,p in events if t>s and a==aid])]:
                for mr,rr,tag in [('GET','draft-record','detail'),('PUT','draft-record','save'),('POST','draft-attach','attach'),('DELETE','draft-record','delete'),('PATCH','inspection-status','status'),('POST','inspection-submit','submit'),('GET','inspection-record','inspection_detail')]:
                    if any(m==mr and ro==rr and 200<=c<300 for m,ro,c in seq):relations[k,method,r,code,label+'_same_id_'+tag]+=1
    return dict(counts=dict(cnt),photos=[list(k)+[v] for k,v in sorted(photos.items())],errors=[list(k)+[v] for k,v in sorted(errors.items())],relations=[list(k)+[v] for k,v in sorted(relations.items())]),oldest,latest
def collect():
    now=dt.datetime.now(UTC);lines=[];seen=set();limits=0
    oldest=latest=None
    for p in PATHS:
        try:
            with os.fdopen(os.open(p,os.O_RDONLY|os.O_NONBLOCK|os.O_NOFOLLOW),'rb') as f:
                st=os.fstat(f.fileno());inode=(st.st_dev,st.st_ino)
                if not stat.S_ISREG(st.st_mode):raise ValueError()
                if inode in seen:continue
                seen.add(inode)
                if p.endswith('.gz'):
                    with gzip.GzipFile(fileobj=f) as g: data=g.read(CAP+1)
                else:
                    off=max(0,st.st_size-CAP);f.seek(off)
                    if off:f.readline(65536)
                    data=f.read(CAP+1)
                if len(data)>CAP or (data and not data.endswith(b'\n')):raise ValueError()
            lines.extend(data.splitlines())
            _,oldest,latest=scan(lines,now)
            if oldest and oldest<=START:break
        except (OSError,ValueError,EOFError):limits+=1
    r,oldest,latest=scan(lines,now)
    r.update(dict(at=now.strftime('%Y-%m-%dT%H:%M:%SZ'),start=START.strftime('%Y-%m-%dT%H:%M:%SZ'),coverage=bool(not limits and oldest and oldest<=START and latest and latest>=now-dt.timedelta(minutes=2)),limits=limits,source_count=len(seen),latest_age_seconds=int((now-latest).total_seconds()) if latest else None,backend=marker('/opt/reestr/app/VERSION'),web=marker('/opt/reestr/app/build/web/frontend-commit.txt')))
    return r
TIME_FMT=re.compile(r'\d{4}-\d\d-\d\dT\d\d:\d\d(?::\d\d)?Z')
CT={'window','excluded_payment','parsed','unparsed','unparsed_photo_hint','untimed','overlong'}
TAGS={'requests','id_linkable','no_later_exact_path_2xx','distinct_paths','distinct_ids'}|{a+'_exact_path_'+b+'_2xx' for a in ['prior','later'] for b in ['get','post']}|{a+'_same_method_2xx' for a in ['prior','later']}|{a+'_same_id_'+t for a in ['prior','later'] for t in ['detail','save','attach','delete','status','submit','inspection_detail']}
def validate(r):
    assert set(r)=={'counts','photos','errors','relations','at','start','coverage','limits','source_count','latest_age_seconds','backend','web'}
    assert TIME_FMT.fullmatch(r['at']) and r['start']==START.strftime('%Y-%m-%dT%H:%M:%SZ') and type(r['coverage']) is bool
    assert all(re.fullmatch('[0-9a-f]{40}',r[k]) for k in ('backend','web'))
    assert type(r['limits']) is int and 0<=r['limits']<=3 and type(r['source_count']) is int and 0<=r['source_count']<=3
    assert r['latest_age_seconds'] is None or type(r['latest_age_seconds']) is int and -60<=r['latest_age_seconds']<172800
    assert set(r['counts'])<=CT and all(type(v) is int and 0<=v<1000000 for v in r['counts'].values())
    assert r['counts'].get('window',0)==sum(r['counts'].get(k,0) for k in ('parsed','unparsed','excluded_payment'))
    for phase_,m,ro,c,n in r['photos']:assert phase_ in PHASE and m in METHODS and ro in ROUTES and type(c) is int and 100<=c<=599 and type(n) is int and 0<n<1000000
    for target_,phase_,minu,m,ro,c,n in r['errors']:assert target_ in TARGET and phase_ in PHASE and TIME_FMT.fullmatch(minu) and m in METHODS and ro in ROUTES and type(c) is int and 400<=c<=599 and type(n) is int and 0<n<1000000
    for target_,m,ro,c,t,n in r['relations']:assert target_ in TARGET and m in METHODS and ro in ROUTES and type(c) is int and 400<=c<=599 and t in TAGS and type(n) is int and 0<n<1000000
    return r
def selftest():
    i='11111111-1111-1111-1111-111111111111'
    p='/api/v1/inspection-drafts/'+i
    def l(sec,m,path,c):return f'PRIVATE [31/Dec/2026:00:00:{sec:02} +0000] "{m} {path}?SECRET=abc HTTP/1.1" {c} 0'.encode()
    lines=[l(0,'POST',p+'/files/a',200),l(1,'GET',p+'/files/a',404),l(2,'GET',p+'/files/b',200),l(3,'GET',p+'/files/a',200),l(4,'DELETE',p,200),l(5,'GET','/public/photos/no',404),l(6,'GET','/public/photos/no',200)]
    lines += [f'PRIVATE [30/Dec/2026:07:00:{sec:02} +0000] "POST {p}/files/a?SECRET=abc HTTP/1.1" {code} 0'.encode() for sec,code in [(1,409),(2,409),(3,201)]]
    r,old,late=scan(lines,MORNING)
    r.update(dict(at=MORNING.strftime('%Y-%m-%dT%H:%M:%SZ'),start=START.strftime('%Y-%m-%dT%H:%M:%SZ'),coverage=False,limits=0,source_count=1,latest_age_seconds=10,backend='a'*40,web='b'*40))
    validate(r)
    assert ['previous-12h','POST','draft-photo',409,'distinct_paths',1] in r['relations']
    assert ['previous-12h','POST','draft-photo',409,'later_same_method_2xx',2] in r['relations']
    assert ['today-05h','GET','draft-photo',404,'distinct_ids',1] in r['relations']
    assert ['today-05h','GET','draft-photo',404,'prior_exact_path_post_2xx',1] in r['relations']
    assert ['today-05h','GET','draft-photo',404,'later_exact_path_get_2xx',1] in r['relations']
    assert ['today-05h','GET','draft-photo',404,'later_same_id_delete',1] in r['relations']
    assert ['today-05h','GET','non-api-photo',404,'later_same_method_2xx',1] in r['relations']
    assert route('/storage/inspections/example/photos/example')[0]=='non-api-photo-storage'
    assert route('/wp-content/photos/example')[0]=='non-api-photo-cms'
    assert route('/assets/photos/example')[0]=='non-api-photo-assets'
    assert i not in repr(r) and 'PRIVATE' not in repr(r) and 'SECRET' not in repr(r)
    print('synthetic method/error/lineage/privacy tests passed')
if __name__=='__main__':
    try:
        if sys.argv[1:]==['--selftest']:selftest()
        elif sys.argv[1:]==['--validate']:print(json.dumps(validate(json.loads(sys.stdin.read(1_000_000))),separators=(',',':')))
        elif not sys.argv[1:]:print(json.dumps(validate(collect()),separators=(',',':')))
        else:raise ValueError()
    except Exception:
        print('PHOTO_AGGREGATE_UNAVAILABLE',file=sys.stderr);sys.exit(1)
