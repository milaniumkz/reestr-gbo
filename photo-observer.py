#!/usr/bin/env python3
"""Fixed-source, bounded read-only observer. Never reads .env, DB, media or request bodies."""
import collections
import datetime as dt
import gzip
import json
import os
import re
import select
import stat
import subprocess
import sys
import time

UTC = dt.timezone.utc
MAX_FILE = 16 * 1024 * 1024
MAX_TOTAL = 128 * 1024 * 1024
MAX_LINE = 65536
COMPONENTS = frozenset('collector disk ram backup_storage inspection_storage release_storage log_storage docker_storage containerd_storage test_storage backend admin technical nginx postgres redis identity_engine photo_engine inspections drafts photos role_routing'.split())
CODES = frozenset(('BYTES_ALLOCATED BYTES_TOTAL BYTES_FREE BYTES_AVAILABLE DISK_FULL DISK_LOW SERVICE_ACTIVE SERVICE_INACTIVE SERVICE_RESTARTS SOURCE_FOUND SOURCE_MISSING SOURCE_READ_FAILED SOURCE_TIMEOUT SOURCE_LIMIT SOURCE_LINES_SCANNED SOURCE_TIMED_RECORDS SOURCE_UNTIMED_RECORDS SOURCE_WINDOW_RECORDS UNCLASSIFIED_RECORDS LOG_ERROR LOG_WARNING HTTP_SUCCESS HTTP_NOT_MODIFIED HTTP_REDIRECT HTTP_OTHER_3XX HTTP_OTHER_4XX HTTP_OTHER_5XX COLLECTOR_FAILED COLLECTION_COMPLETE SSH_FAILED DRAFT_IN_USE DRAFT_LEASE_REQUIRED DRAFT_DELIVERED DRAFT_VERSION_CONFLICT PHOTO_READ_FAILED PHOTO_SAVE_FAILED CERTIFICATE_NUMBER_CONFLICT ROLE_ACCESS_DENIED ENOSPC ENOMEM').split()) | frozenset('HTTP_' + str(n) for n in (400,401,403,404,408,409,413,415,422,429,499,500,502,503,504))
VOLUME_PATHS = (('backup_storage','/opt/reestr/backups'),('inspection_storage','/opt/reestr/storage'),('release_storage','/opt/reestr/releases'),('log_storage','/var/log'),('docker_storage','/var/lib/docker'),('containerd_storage','/var/lib/containerd'),('test_storage','/opt/reestr-test'))
UNITS = (('backend','reestr-backend'),('admin','reestr-admin'),('technical','reestr-tech'),('nginx','nginx'),('postgres','postgresql'),('redis','redis-server'))
CONTAINERS = (('identity_engine','reestr-identity'),('photo_engine','reestr-photo'))
LOGS = (('backend','/var/log/reestr/backend.log'),('backend','/var/log/reestr/backend-error.log'),('admin','/var/log/reestr/admin.log'),('technical','/var/log/reestr/tech.log'),('nginx','/var/log/nginx/access.log'))
PAYMENT = re.compile(r'(?i)\b(payment[s]?|billing|invoice[s]?|refund[s]?|transaction[s]?|bank|wallet)\b|плат[её]ж|реквизит')
NGINX_TIME = re.compile(r'\[(\d{2}/[A-Za-z]{3}/\d{4}:\d{2}:\d{2}:\d{2} [+-]\d{4})\]')
ISO_TIME = re.compile(r'(?<!\d)(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2}))(?!\d)')
HTTP = re.compile(r'"(?:GET|POST|PUT|PATCH|DELETE|OPTIONS|HEAD) ([^\s"]+) HTTP/[\d.]+"\s+(\d{3})\b')
PATTERNS = (
 ('DRAFT_IN_USE',re.compile(r'\bDRAFT_IN_USE\b')),
 ('DRAFT_LEASE_REQUIRED',re.compile(r'\bDRAFT_LEASE_REQUIRED\b')),
 ('DRAFT_DELIVERED',re.compile(r'\bDRAFT_DELIVERED\b')),
 ('DRAFT_VERSION_CONFLICT',re.compile(r'\bDRAFT_VERSION_CONFLICT\b')),
 ('CERTIFICATE_NUMBER_CONFLICT',re.compile(r'свидетельство с таким номером уже есть',re.I)),
 ('PHOTO_READ_FAILED',re.compile(r'не удалось (?:прочитать|открыть) (?:фото|фотограф)',re.I)),
 ('PHOTO_SAVE_FAILED',re.compile(r'(?:PHOTO_UPLOAD_FAILED|PHOTO_SAVE_FAILED)')),
 ('ENOSPC',re.compile(r'\bENOSPC\b|No space left on device',re.I)),
 ('ENOMEM',re.compile(r'\bENOMEM\b|out of memory|heap out of memory',re.I)),
)


def row(code, component, count, stamp):
    if code not in CODES or component not in COMPONENTS or type(count) is not int or not 0 <= count < 2**63:
        raise ValueError('Invalid aggregate')
    return {'code':code,'component':component,'time':stamp.astimezone(UTC).strftime('%Y-%m-%dT%H:%M:%SZ'),'count':count}


def validate_report(text):
    if len(text) > 2 * 1024 * 1024:
        raise ValueError('Invalid report')
    rows=[]
    for line in text.splitlines():
        try:
            item=json.loads(line)
            if set(item) != {'code','component','time','count'} or not isinstance(item['time'],str) or not re.fullmatch(r'\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z',item['time']):
                raise ValueError()
            clean=row(item['code'],item['component'],item['count'],dt.datetime.strptime(item['time'],'%Y-%m-%dT%H:%M:%SZ').replace(tzinfo=UTC))
            rows.append(clean)
        except (ValueError,TypeError,KeyError,OverflowError):
            raise ValueError('Invalid report') from None
    if not rows or not any(r['code']=='COLLECTION_COMPLETE' and r['component']=='collector' and r['count']==1 for r in rows):
        raise ValueError('Incomplete report')
    return rows


def event_time(line):
    """Only explicit timezone-aware times count towards the 24-hour window."""
    try:
        if line.startswith('{'):
            obj=json.loads(line)
            if '__REALTIME_TIMESTAMP' in obj:
                return dt.datetime.fromtimestamp(int(obj['__REALTIME_TIMESTAMP']) / 1_000_000,UTC)
            for key in ('timestamp','time','ts'):
                value=obj.get(key)
                if isinstance(value,str) and ISO_TIME.fullmatch(value):
                    return dt.datetime.fromisoformat(value.replace('Z','+00:00')).astimezone(UTC)
        match=NGINX_TIME.search(line)
        if match:
            return dt.datetime.strptime(match[1],'%d/%b/%Y:%H:%M:%S %z').astimezone(UTC)
        match=ISO_TIME.search(line)
        if match:
            return dt.datetime.fromisoformat(match[1].replace('Z','+00:00')).astimezone(UTC)
    except (ValueError,TypeError,OverflowError,KeyError):
        pass
    return None


def classify(line, source):
    if PAYMENT.search(line):
        return None
    http=HTTP.search(line)
    if http:
        route=http[1].split('?',1)[0]
        if re.search(r'/(?:photos|photo-moderation)(?:/|$)|/files/',route): component='photos'
        elif re.search(r'/inspection-drafts(?:/|$)',route): component='drafts'
        elif re.search(r'/inspections/[^/]+/(?:submit|approve|reject|status|review-data|admin-data|quality-review(?:/|$)|quality(?:/|$))|/quality(?:/|$)',route): component='role_routing'
        elif re.search(r'/inspections(?:/|$)',route): component='inspections'
        else: return None
        status=int(http[2]); code='HTTP_'+str(status)
        if not 200 <= status <= 599: return None
        if status < 300: code='HTTP_SUCCESS'
        elif status == 304: code='HTTP_NOT_MODIFIED'
        elif status in (301,302,303,307,308): code='HTTP_REDIRECT'
        elif status < 400: code='HTTP_OTHER_3XX'
        elif code not in CODES: code='HTTP_OTHER_4XX' if status < 500 else 'HTTP_OTHER_5XX'
        return code,component
    for code,pattern in PATTERNS:
        if pattern.search(line):
            component='drafts' if code.startswith('DRAFT_') else 'photos' if code.startswith('PHOTO_') else 'inspections' if code.startswith('CERTIFICATE_') else source
            return code,component
    if re.search(r'(?i)\b(error|exception|failed|failure|fatal)\b',line): return 'LOG_ERROR',source
    if re.search(r'(?i)\bwarn(?:ing)?\b',line): return 'LOG_WARNING',source
    return None


class Observer:
    def __init__(self, now=None, emit=None):
        self.now=now or dt.datetime.now(UTC)
        self.since=self.now-dt.timedelta(hours=24)
        self.emit=emit or (lambda item: print(json.dumps(item,separators=(',',':')),flush=True))
        self.counts=collections.Counter()
        self.bytes_read=0
        self.deadline=time.monotonic()+180

    def point(self,code,component,count):
        self.emit(row(code,component,count,self.now))

    def add(self,code,component,stamp=None):
        stamp=(stamp or self.now).replace(minute=0,second=0,microsecond=0)
        self.counts[(code,component,stamp)]+=1

    def scan(self, line, source):
        self.add('SOURCE_LINES_SCANNED',source)
        if PAYMENT.search(line): return
        stamp=event_time(line)
        if stamp is None:
            self.add('SOURCE_UNTIMED_RECORDS',source);return
        self.add('SOURCE_TIMED_RECORDS',source)
        if not self.since <= stamp <= self.now: return
        self.add('SOURCE_WINDOW_RECORDS',source)
        event=classify(line,source)
        if event: self.add(*event,stamp)
        else: self.add('UNCLASSIFIED_RECORDS',source,stamp)

    def command(self,args,component,timeout=12):
        if time.monotonic() > self.deadline:
            self.point('SOURCE_TIMEOUT',component,1);return None
        timeout=min(timeout,max(1,self.deadline-time.monotonic()))
        try:
            return subprocess.run(args,check=True,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,text=True,timeout=timeout,env={'PATH':'/usr/sbin:/usr/bin:/sbin:/bin','LC_ALL':'C'}).stdout
        except subprocess.TimeoutExpired:
            self.point('SOURCE_TIMEOUT',component,1)
        except (OSError,subprocess.SubprocessError):
            self.point('SOURCE_READ_FAILED',component,1)
        return None

    def resources(self):
        # Sizes first. Fixed paths; du never follows directory symlinks or crosses mounts.
        disk=os.statvfs('/')
        total=disk.f_blocks*disk.f_frsize;available=disk.f_bavail*disk.f_frsize
        self.point('BYTES_TOTAL','disk',total)
        self.point('BYTES_AVAILABLE','disk',available)
        if available==0: self.point('DISK_FULL','disk',1)
        elif available < 2*1024**3: self.point('DISK_LOW','disk',1)
        for component,path in VOLUME_PATHS:
            if not os.path.exists(path): self.point('SOURCE_MISSING',component,1);continue
            raw=self.command(['du','-x','-s','-B1','--',path],component,25)
            if raw:
                try: self.point('BYTES_ALLOCATED',component,int(raw.split()[0]))
                except (ValueError,IndexError): self.point('SOURCE_READ_FAILED',component,1)

    def services(self):
        for component,unit in UNITS:
            raw=self.command(['systemctl','show',unit,'--property=ActiveState,NRestarts'],component)
            if raw is None: continue
            props=dict(line.split('=',1) for line in raw.splitlines() if '=' in line)
            self.point('SERVICE_ACTIVE' if props.get('ActiveState')=='active' else 'SERVICE_INACTIVE',component,1)
            try:self.point('SERVICE_RESTARTS',component,int(props.get('NRestarts','0')))
            except ValueError:self.point('SOURCE_READ_FAILED',component,1)
        for component,name in CONTAINERS:
            raw=self.command(['docker','inspect','--format','{{.State.Running}}',name],component)
            if raw is not None: self.point('SERVICE_ACTIVE' if raw.strip()=='true' else 'SERVICE_INACTIVE',component,1)

    def file(self,source,path):
        try:
            fd=os.open(path,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK)
        except FileNotFoundError:self.point('SOURCE_MISSING',source,1);return
        except OSError:self.point('SOURCE_READ_FAILED',source,1);return
        try:
            with os.fdopen(fd,'rb') as raw:
                info=os.fstat(raw.fileno())
                if not stat.S_ISREG(info.st_mode):self.point('SOURCE_READ_FAILED',source,1);return
                self.point('SOURCE_FOUND',source,1)
                compressed=path.endswith('.gz')
                if not compressed and info.st_size>MAX_FILE:
                    raw.seek(info.st_size-MAX_FILE);raw.readline(MAX_LINE)
                    self.point('SOURCE_LIMIT',source,1)
                stream=gzip.GzipFile(fileobj=raw) if compressed else raw
                used=0
                while True:
                    if used>=MAX_FILE or self.bytes_read>=MAX_TOTAL or time.monotonic()>self.deadline:
                        self.point('SOURCE_LIMIT',source,1);break
                    data=stream.readline(min(MAX_LINE+1,MAX_FILE-used,MAX_TOTAL-self.bytes_read))
                    if not data:break
                    used+=len(data);self.bytes_read+=len(data)
                    if len(data)>MAX_LINE or not data.endswith(b'\n'):
                        self.point('SOURCE_LIMIT',source,1)
                        while data and not data.endswith(b'\n') and used<MAX_FILE and self.bytes_read<MAX_TOTAL:
                            data=stream.readline(min(MAX_LINE,MAX_FILE-used,MAX_TOTAL-self.bytes_read))
                            used+=len(data);self.bytes_read+=len(data)
                        continue
                    self.scan(data.decode('utf-8','replace'),source)
        except (OSError,EOFError,ValueError):self.point('SOURCE_READ_FAILED',source,1)

    def journal(self,component,unit):
        args=['journalctl','--no-pager','--quiet','--output=json','--since',self.since.isoformat(),'--until',self.now.isoformat(),'-u',unit]
        process=None
        try:
            process=subprocess.Popen(args,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,env={'PATH':'/usr/sbin:/usr/bin:/sbin:/bin','LC_ALL':'C'})
            self.point('SOURCE_FOUND',component,1)
            end=min(self.deadline,time.monotonic()+12);used=0;pending=b'';ended=False
            while True:
                if time.monotonic()>end or used>=MAX_FILE or self.bytes_read>=MAX_TOTAL:
                    self.point('SOURCE_LIMIT',component,1);break
                ready,_,_=select.select([process.stdout],[],[],.2)
                if not ready:continue
                block=os.read(process.stdout.fileno(),min(65536,MAX_FILE-used,MAX_TOTAL-self.bytes_read))
                if not block:ended=True;break
                used+=len(block);self.bytes_read+=len(block);pending+=block
                while b'\n' in pending:
                    line,pending=pending.split(b'\n',1)
                    if len(line)<=MAX_LINE:self.scan(line.decode('utf-8','replace'),component)
                    else:self.point('SOURCE_LIMIT',component,1)
                if len(pending)>MAX_LINE:
                    self.point('SOURCE_LIMIT',component,1);break
            if not ended and process.poll() is None:process.kill()
            if process.wait(timeout=2)!=0:self.point('SOURCE_READ_FAILED',component,1)
        except (OSError,subprocess.SubprocessError):self.point('SOURCE_READ_FAILED',component,1)
        finally:
            if process and process.poll() is None:process.kill();process.wait()

    def run(self):
        self.resources();self.services()
        for source,base in LOGS:
            for suffix in ('','.1','.2.gz'):self.file(source,base+suffix)
        for component,unit in UNITS:self.journal(component,unit)
        for (code,component,stamp),count in sorted(self.counts.items()):self.emit(row(code,component,count,stamp))
        self.point('COLLECTION_COMPLETE','collector',1)


# Incident scope: Dec 23 2026 14:00–16:00 UTC+5. Compare one hour either side;
# aggregate only and use one-run keyed pseudonyms in memory.
import hmac
import hashlib,hmac
START=dt.datetime(2026,12,24,9,tzinfo=UTC)
END=START+dt.timedelta(hours=1)
AFTER=dt.datetime(2026,12,25,4,tzinfo=UTC)
SOURCES={'nginx','nginx_error','backend_file','backend_error_file','backend_journal'}
META={'SOURCE_FOUND','SOURCE_MISSING','SOURCE_READ_FAILED','SOURCE_LIMIT','SOURCE_TIMEOUT'}
COVERAGE={'before','hour','after','later','untimed','local_timezone_inferred'}
SLOTS=set('primary_cylinder primary_vehicle primary_tech cylinder_label_2 tech_passport_back applicant_application applicant_questionnaire gas_work_record cylinder_work_record gas_inspection_report cylinder_inspection_report cylinder_work_record_2 cylinder_inspection_report_2 certificate_document certificate_document_2'.split())
UUID=r'[a-f\d-]{36}'
DRAFT=re.compile(r'^/api/v1/inspection-drafts/('+UUID+r')(?:/(.*))?/?$',re.I)
INS=re.compile(r'^/api/v1/inspections/('+UUID+r')(?:/(.*))?/?$',re.I)
ACCESS=re.compile(r'"(?P<method>GET|POST|PUT|PATCH|DELETE|OPTIONS|HEAD) (?P<path>[^ "\\]+) HTTP/[0-9.]+"\s+(?P<status>[0-9]{3})\b')
OPS={'draft-upload','draft-read','draft-save','draft-detail','attach','claim','heartbeat','release','inspection-photo','photo-read','photo-rotate','photo-review','photo-review-status','photo-other','inspection-status','draft-delete','inspection-detail'}
PHOTO={'draft-upload','draft-read','inspection-photo','photo-read','photo-rotate','photo-review','photo-review-status','photo-other'}
REASONS={'DRAFT_IN_USE','DRAFT_LEASE_REQUIRED','DRAFT_DELIVERED','DRAFT_VERSION_CONFLICT','PHOTO_SAVE_FAILED','PHOTO_READ_FAILED','ENOSPC','ENOMEM'}
STATES={'active','inactive','failed','activating','deactivating','reloading'}
ERROR_REQUEST=re.compile(r'request: "(GET|POST|PUT|PATCH|DELETE|OPTIONS|HEAD) ([^ "]*) HTTP/[0-9.]+"')
GATEWAY=(
 ('CLIENT_BODY_TIMEOUT',re.compile(r'client timed out.*while reading client request body',re.I)),
 ('CLIENT_HEADER_TIMEOUT',re.compile(r'client timed out.*while reading client request headers?',re.I)),
 ('CLIENT_BODY_CLOSED',re.compile(r'client prematurely closed (?:connection|stream).*while reading client request body',re.I)),
 ('UPSTREAM_TIMEOUT',re.compile(r'upstream timed out|upstream request timeout',re.I)),
 ('UPSTREAM_REFUSED',re.compile(r'connect\(\) failed \(111: Connection refused\)|no live upstreams',re.I)),
 ('UPSTREAM_RESET',re.compile(r'connection reset by peer|recv\(\) failed \(104:',re.I)),
 ('UPSTREAM_PREMATURE_CLOSE',re.compile(r'upstream prematurely closed connection',re.I)),
 ('UPSTREAM_INVALID_HEADER',re.compile(r'upstream sent (?:invalid|too big) header',re.I)),
 ('REQUEST_BODY_LIMIT',re.compile(r'client intended to send too large body',re.I)),
 ('BODY_WRITE_FAILURE',re.compile(r'No space left on device|ENOSPC',re.I)))
GATEWAY_CODES={k for k,_ in GATEWAY}
def classify_route(m,path):
    if path.rstrip('/')=='/api/v1/inspections/photo-moderation/check' and m=='POST':return 'photo-review',None,None
    if path.rstrip('/')=='/api/v1/inspections/photo-moderation/status' and m=='GET':return 'photo-review-status',None,None
    q=DRAFT.fullmatch(path)
    if q:
        id,tail=q.groups();tail=(tail or '').rstrip('/')
        if not tail:
            return {'PUT':'draft-save','GET':'draft-detail','DELETE':'draft-delete'}.get(m),id,None
        if m=='POST' and tail in {'claim','heartbeat','release'}:return tail,id,None
        if tail.startswith('files/'):
            slot=tail[6:]
            if slot in SLOTS:
                return {'POST':'draft-upload','GET':'draft-read'}.get(m),id,slot
            return 'photo-other',id,None
        if tail.startswith('attach/') and m=='POST':return 'attach',id,None
    q=INS.fullmatch(path)
    if q:
        id,tail=q.groups();tail=(tail or '').rstrip('/')
        if tail=='photos':
            return {'POST':'inspection-photo','GET':'photo-read'}.get(m),id,None
        if tail.startswith('photos/') and tail.endswith('/rotate') and m=='POST':return 'photo-rotate',id,None
        if tail in {'submit','status'} and m in {'PATCH','POST'}:return 'inspection-status',id,None
        if not tail and m=='GET':return 'inspection-detail',id,None
    if re.search(r'/(?:photos|photo-moderation)(?:/|$)|/files/',path):return 'photo-other',None,None
    return None,None,None
def statuscode(n):return str(n) if n in {400,401,403,404,408,409,413,415,422,429,499,500,502,503,504} else 'ok' if 200<=n<300 else 'other'
class PhotoIncident(Observer):
    def __init__(self):
        super().__init__(now=AFTER)
        self.since=START; self.stats=collections.Counter();self.key=os.urandom(32)
        self.events=[];self.gateway_events=[]
    def point(self,code,component,count):
        if code in META:self.stats['coverage',component,code]+=count
    def scan(self,line,source):
        stamp=event_time(line)
        if stamp is None and source=='nginx_error':
            m=re.match(r'^(\d{4}/\d{2}/\d{2} \d{2}:\d{2}:\d{2}) ',line)
            if m:
                try:
                    stamp=dt.datetime.strptime(m[1],'%Y/%m/%d %H:%M:%S').astimezone(UTC)
                    self.stats['coverage',source,'local_timezone_inferred']+=1
                except (ValueError,OverflowError):pass
        if stamp is None:self.stats['coverage',source,'untimed']+=1;return
        period='before' if stamp<START else 'hour' if stamp<END else 'after' if stamp<AFTER else 'later'
        self.stats['coverage',source,period]+=1
        if period not in {'hour','after'} or PAYMENT.search(line):return
        if source=='nginx':
            match=ACCESS.search(line)
            if not match:return
            op,id,slot=classify_route(match['method'],match['path'].split('?',1)[0])
            if not op:return
            code=statuscode(int(match['status']))
            if period=='hour':self.stats['http',stamp.strftime('%M'),op,code]+=1
            alias=hmac.new(self.key,id.lower().encode(),hashlib.sha256).digest() if id else None
            if alias or (period=='hour' and op in PHOTO and code in {'408','409'}):
                self.events.append((stamp,op,code,alias,slot))
        elif source=='nginx_error':
            if period!='hour':return
            request=ERROR_REQUEST.search(line)
            if not request:return
            op,id,slot=classify_route(request[1],request[2].split('?',1)[0])
            if op!='draft-upload' or not id or not slot:return
            alias=hmac.new(self.key,id.lower().encode(),hashlib.sha256).digest()
            for reason,pattern in GATEWAY:
                if pattern.search(line):
                    self.stats['gateway',stamp.strftime('%M'),reason]+=1
                    self.gateway_events.append((stamp,alias,slot,reason))
        else:
            if period!='hour':return
            for reason,pattern in PATTERNS:
                if reason in REASONS and pattern.search(line):self.stats['reason',source,stamp.strftime('%M'),reason]+=1
    def report(self):
        targets=[x for x in self.events if START<=x[0]<END and x[1] in PHOTO and x[2] in {'408','409'}]
        groups={}
        for stamp,op,code,alias,slot in targets:
            self.stats['incidents',op,code]+=1
            if alias and slot:
                for reason in {r for s,a,sl,r in self.gateway_events if alias==a and slot==sl and abs((s-stamp).total_seconds())<=5}:
                    self.stats['matched_gateway',op,code,reason]+=1
            if alias and slot:
                key=(alias,slot)
                groups.setdefault(key,[]).append((stamp,op,code))
            else:
                self.stats['unlinked',op,code]+=1
        for (alias,slot),err in groups.items():
            first=min(x[0] for x in err);last=max(x[0] for x in err)
            self.stats['groups','draft-slot','affected']+=1
            self.stats['groups','draft-slot','multiple_failed_requests' if len(err)>1 else 'single_failed_request']+=1
            related=[(s,op,code) for s,op,code,a,sl in self.events if alias==a and s>last and (sl==slot or op in {'draft-save','draft-detail','attach','draft-delete','inspection-status','inspection-detail'})]
            for tag,op in [('later_upload_ok','draft-upload'),('later_read_ok','draft-read'),('later_save_ok','draft-save'),('later_detail_ok','draft-detail'),('later_attach_ok','attach'),('later_delete_ok','draft-delete'),('later_status_ok_same_id','inspection-status')]:
                if any(o==op and c=='ok' for _,o,c in related):
                    self.stats['groups','draft-slot',tag]+=1
            if not any(o in {'draft-upload','draft-read'} and c=='ok' for _,o,c in related):self.stats['groups','draft-slot','no_later_slot_success']+=1
        # An HTTP success alone cannot prove the same SHA256 original; no DB or file reads.
        return [list(k)+[v] for k,v in sorted(self.stats.items())]
    def run(self):
        for source,base in [('nginx','/var/log/nginx/access.log'),('nginx_error','/var/log/nginx/error.log'),('backend_file','/var/log/reestr/backend.log'),('backend_error_file','/var/log/reestr/backend-error.log')]:
            for suffix in ('','.1','.2.gz'):self.file(source,base+suffix)
        self.journal('backend_journal','reestr-backend')
        return self.report()
def fixed(path):
    fd=os.open(path,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK)
    with os.fdopen(fd,'rb') as f:
        if not stat.S_ISREG(os.fstat(f.fileno()).st_mode):raise ValueError()
        sha=f.read(101).decode('ascii').strip()
        if not re.fullmatch(r'[a-f0-9]{40}',sha):raise ValueError()
        return sha
def validate(report):
    if type(report) is not dict or set(report)!={'backend','web','rows'}:raise ValueError()
    for key in ('backend','web'):
        if not isinstance(report[key],str) or not re.fullmatch(r'[a-f0-9]{40}',report[key]):raise ValueError()
    rows=report['rows']
    if type(rows) is not list or not 1<=len(rows)<=4000:raise ValueError()
    minutes={f'{n:02}' for n in range(60)}
    statcodes={'400','401','403','404','408','409','413','415','422','429','499','500','502','503','504','ok','other'}
    seen=set()
    for r in rows:
        k,*v,count=r
        if type(count) is not int or not 0<count<10000000:raise ValueError()
        if k=='coverage' and len(v)==2 and v[0] in SOURCES and v[1] in META|COVERAGE:pass
        elif k=='http' and len(v)==3 and v[0] in minutes and v[1] in OPS and v[2] in statcodes:pass
        elif k=='reason' and len(v)==3 and v[0] in SOURCES-{'nginx'} and v[1] in minutes and v[2] in REASONS:pass
        elif k in {'incidents','unlinked'} and len(v)==2 and v[0] in PHOTO and v[1] in {'408','409'}:pass
        elif k=='gateway' and len(v)==2 and v[0] in minutes and v[1] in GATEWAY_CODES:pass
        elif k=='matched_gateway' and len(v)==3 and v[0]=='draft-upload' and v[1] in {'408','409'} and v[2] in GATEWAY_CODES:pass
        elif k=='groups' and len(v)==2 and v[0]=='draft-slot' and v[1] in {'affected','multiple_failed_requests','single_failed_request','later_upload_ok','later_read_ok','later_save_ok','later_detail_ok','later_attach_ok','later_delete_ok','later_status_ok_same_id','no_later_slot_success'}:pass
        else:raise ValueError()
        key=tuple(r[:-1])
        if key in seen:raise ValueError()
        seen.add(key)
    if ('coverage','nginx','SOURCE_FOUND') not in seen:raise ValueError()
    return report
def selftest():
    c=PhotoIncident();c.point('SOURCE_FOUND','nginx',1)
    id='12345678-1234-1234-1234-123456789abc'
    def line(t,method,path,status):return f'PRIVATE [24/Dec/2026:{t} +0500] "{method} {path}?private=true HTTP/1.1" {status} 0'
    c.scan(line('14:06:01','POST',f'/api/v1/inspection-drafts/{id}/files/primary_cylinder',408),'nginx')
    c.scan(line('14:07:01','POST',f'/api/v1/inspection-drafts/{id}/files/primary_cylinder',409),'nginx')
    c.scan(line('15:10:01','POST',f'/api/v1/inspection-drafts/{id}/files/primary_vehicle',200),'nginx')
    c.scan(line('15:11:01','GET',f'/api/v1/inspection-drafts/{id}',200),'nginx')
    c.scan(line('15:12:01','POST',f'/api/v1/inspection-drafts/{id}/files/primary_cylinder',200),'nginx')
    c.scan(line('14:08:01','POST','/api/v1/inspections/photo-moderation/check',408),'nginx')
    c.scan('2026-12-24T09:06:02Z client timed out (110: Connection timed out) while reading client request body, request: "POST /api/v1/inspection-drafts/'+id+'/files/primary_cylinder HTTP/1.1"','nginx_error')
    out=validate({'backend':'a'*40,'web':'b'*40,'rows':c.report()})
    assert ['groups','draft-slot','affected',1] in out['rows']
    assert ['matched_gateway','draft-upload','408','CLIENT_BODY_TIMEOUT',1] in out['rows']
    assert ['groups','draft-slot','later_upload_ok',1] in out['rows']
    assert ['groups','draft-slot','later_detail_ok',1] in out['rows']
    assert ['unlinked','photo-review','408',1] in out['rows']
    assert all(x not in json.dumps(out) for x in (id,'PRIVATE','private','primary_cylinder','primary_vehicle'))
    try:validate({'backend':'a'*40,'web':'b'*40,'rows':out['rows']+[['http','06',id,'408',1]]})
    except ValueError:pass
    else:raise AssertionError()
if __name__=='__main__':
    try:
        if sys.argv[1:]==['--selftest']:selftest();print('privacy and retry classification tests passed')
        elif sys.argv[1:]==['--validate']:print(json.dumps(validate(json.loads(sys.stdin.read(1000000)))))
        elif not sys.argv[1:]:print(json.dumps(validate({'backend':fixed('/opt/reestr/app/VERSION'),'web':fixed('/opt/reestr/app/build/web/frontend-commit.txt'),'rows':PhotoIncident().run()})))
        else:raise ValueError()
    except Exception:
        print('Fixed read-only aggregate failed; raw output withheld',file=sys.stderr);sys.exit(1)
