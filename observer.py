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


# Incident scope: Dec 30 2026 09:00–17:00 UTC+5. Compare one hour either side;
# aggregate only and use one-run keyed pseudonyms in memory.
import hmac
import hashlib
START=dt.datetime(2026,12,30,4,tzinfo=UTC)
END=START+dt.timedelta(hours=8)
OBS_END=dt.datetime(2026,12,31,3,22,42,tzinfo=UTC)
FAILS={'403','404','409'}
BEFORE=START-dt.timedelta(hours=1)
AFTER=END+dt.timedelta(hours=1)
SOURCES={'nginx','nginx_error','backend_file','backend_error_file','backend_journal'}
META={'SOURCE_FOUND','SOURCE_MISSING','SOURCE_READ_FAILED','SOURCE_LIMIT','SOURCE_TIMEOUT'}
REASONS={'DRAFT_IN_USE','DRAFT_LEASE_REQUIRED','DRAFT_DELIVERED','DRAFT_VERSION_CONFLICT','DRAFT_NOT_FOUND','DRAFT_CHANGED_TEXT','DRAFT_INSPECTOR_ONLY','DRAFT_ORG_DENIED','DRAFT_INSPECTION_DENIED','DRAFT_RELOGIN_REQUIRED','DRAFT_ORG_CHANGE_DENIED','DRAFT_DELETE_DENIED','UPSTREAM_TIMEOUT','UPSTREAM_REFUSED','UPSTREAM_RESET','UPSTREAM_PREMATURE_CLOSE','UPSTREAM_INVALID_HEADER','ENOSPC','ENOMEM'}
OPS={'claim','heartbeat','release','save','attach','draft-file-upload','draft-file-get','draft-detail','draft-list','draft-delete','draft-other','inspection-create','inspection-list','inspection-detail','inspection-status','inspection-photo-upload','inspection-photo-read','inspection-location','inspection-number','inspection-other','legacy-save'}
COVERAGE={'before','incident','after','later','outside','untimed','payment_excluded','local_timezone_inferred'}
ACCESS=re.compile(r'"(?P<method>GET|POST|PUT|PATCH|DELETE|HEAD|OPTIONS) (?P<path>[^ "]+) HTTP/[0-9.]+"\s+(?P<status>[0-9]{3})\b')
DRAFT=re.compile(r'^/api/v1/inspection-drafts(?:/([^/]+)(?:/(.*))?)?/?$')
INSPECTIONS=re.compile(r'^/api/v1/inspections(?:/([^/]+)(?:/(.*))?)?/?$')
SAFE_ID=re.compile(r'^[A-Za-z0-9_.:-]{1,120}$')
TEXT_REASONS=(
 ('DRAFT_NOT_FOUND','Черновик не найден'),
 ('DRAFT_CHANGED_TEXT','Черновик изменён на другом устройстве'),
 ('DRAFT_INSPECTOR_ONLY','Черновики доступны только инспектору'),
 ('DRAFT_ORG_DENIED','Нет доступа к инспекционному органу'),
 ('DRAFT_INSPECTION_DENIED','Нет доступа к инспекции'),
 ('DRAFT_RELOGIN_REQUIRED','Войдите заново'),
 ('DRAFT_ORG_CHANGE_DENIED','Инспекционный орган черновика менять нельзя'),
 ('DRAFT_DELETE_DENIED','Удалить незавершённый черновик может только его автор'))
GATEWAY_PATTERNS=(
 ('UPSTREAM_TIMEOUT',re.compile(r'upstream timed out|upstream request timeout',re.I)),
 ('UPSTREAM_REFUSED',re.compile(r'connect\(\) failed \(111: Connection refused\)|no live upstreams',re.I)),
 ('UPSTREAM_RESET',re.compile(r'connection reset by peer|recv\(\) failed \(104:',re.I)),
 ('UPSTREAM_PREMATURE_CLOSE',re.compile(r'upstream prematurely closed connection',re.I)),
 ('UPSTREAM_INVALID_HEADER',re.compile(r'upstream sent (?:invalid|too big) header',re.I)))
def operation(method,path):
    if method=='POST' and path.rstrip('/')=='/api/v1/inspections/draft-save':return 'legacy-save',None,None
    match=DRAFT.fullmatch(path)
    if match:
        draft,tail=match.groups();tail=(tail or '').rstrip('/')
        if draft and not SAFE_ID.fullmatch(draft):draft=None
        if method=='POST' and tail in {'claim','heartbeat','release'}:return tail,draft,None
        if tail.startswith('files/') and method in {'POST','GET'}:
            typ=tail[6:];return ('draft-file-upload' if method=='POST' else 'draft-file-get'),draft,typ if SAFE_ID.fullmatch(typ) else None
        if method=='POST' and tail.startswith('attach/'):return 'attach',draft,None
        if method=='PUT' and draft and not tail:return 'save',draft,None
        if method=='DELETE' and draft and not tail:return 'draft-delete',draft,None
        if method=='GET' and not tail:return ('draft-detail' if draft else 'draft-list'),draft,None
        return 'draft-other',draft,None
    match=INSPECTIONS.fullmatch(path)
    if not match:return None,None,None
    ident,tail=match.groups();tail=(tail or '').rstrip('/')
    if not ident:return ('inspection-create' if method=='POST' else 'inspection-list' if method=='GET' else 'inspection-other'),None,None
    if ident=='location' or tail=='location/resolve':return 'inspection-location',None,None
    if ident=='certificate-number':return 'inspection-number',None,None
    if method in ('PATCH','POST') and tail in {'submit','status'}:return 'inspection-status',None,None
    if method=='POST' and tail=='photos':return 'inspection-photo-upload',None,None
    if method=='GET' and tail=='photos':return 'inspection-photo-read',None,None
    if method=='GET' and not tail:return 'inspection-detail',None,None
    return 'inspection-other',None,None

def window(stamp):
    if BEFORE<=stamp<START:return 'before'
    if START<=stamp<END:return 'incident'
    if END<=stamp<AFTER:return 'after'
    if stamp>=AFTER:return 'later'
    return 'outside'

def minute(stamp):return stamp.strftime('%H:%M')

class Incident(Observer):
    def __init__(self):
        super().__init__()
        self.since=BEFORE
        self.now=AFTER
        self.stats=collections.Counter()
        self.failure={}
        self.success={}
        self.first_success={}
        self.first_delete={}
        self.key=os.urandom(32)
        self.first_upload={}
        self.upload_events=[]
        self.max_keys=100000
    def point(self,code,component,count):
        if code in META:self.stats['coverage',component,code]+=count
    def pseudonym(self,draft):
        return hmac.new(self.key,draft.encode('utf-8'),hashlib.sha256).digest()
    def scan(self,line,source):
        stamp=event_time(line)
        if stamp is None and source=='nginx_error':
            # Standard nginx error timestamps have no offset. Infer only from server-local timezone, separately flagged.
            m=re.match(r'^(\d{4}/\d{2}/\d{2} \d{2}:\d{2}:\d{2}) ',line)
            if m:
                try:
                    stamp=dt.datetime.strptime(m[1],'%Y/%m/%d %H:%M:%S').astimezone(UTC)
                    self.stats['coverage',source,'local_timezone_inferred']+=1
                except (ValueError,OverflowError):pass
        if stamp is None:self.stats['coverage',source,'untimed']+=1;return
        if stamp>OBS_END:return
        phase=window(stamp)
        self.stats['coverage',source,phase]+=1
        if PAYMENT.search(line):self.stats['coverage',source,'payment_excluded']+=1;return
        if source=='nginx':
            if phase=='outside':return
            match=ACCESS.search(line)
            if not match:return
            method=match['method'];path=match['path'].split('?',1)[0]
            # Same priority as the daily collector: photo category takes precedence.
            if re.search(r'/(?:photos|photo-moderation)(?:/|$)|/files/',path) or not re.search(r'/inspection-drafts(?:/|$)',path):return
            op,draft,typ=operation(method,path)
            if not op:op='draft-other'
            status=int(match['status'])
            if not 200<=status<=599:return
            code=str(status) if str(status) in FAILS else 'ok' if status<300 else 'other'
            if phase in {'before','incident','after'}:
                self.stats['http',minute(stamp),op,method,code]+=1
            # Only exact method, normalized path and target pseudonyms; no identifiers leave process.
            key=(op,self.pseudonym(draft) if draft else None,self.pseudonym(method+' '+path))
            if phase=='incident' and code in FAILS:
                fail=key+(code,)
                if len(self.failure)<self.max_keys or fail in self.failure:
                    first,last,n=self.failure.get(fail,(stamp,stamp,0))
                    self.failure[fail]=(min(stamp,first),max(stamp,last),n+1)
                else:self.stats['coverage',source,'SOURCE_LIMIT']+=1
            if code=='ok' and phase in {'before','incident'}:
                if len(self.first_success)<self.max_keys or key in self.first_success:
                    self.first_success[key]=min(stamp,self.first_success.get(key,stamp))
                else:self.stats['coverage',source,'SOURCE_LIMIT']+=1
                if op=='draft-delete' and method=='DELETE' and key[1]:
                    if len(self.first_delete)<self.max_keys or key[1] in self.first_delete:
                        self.first_delete[key[1]]=min(stamp,self.first_delete.get(key[1],stamp))
                    else:self.stats['coverage',source,'SOURCE_LIMIT']+=1
            if code=='ok' and phase in {'incident','after','later'}:
                if len(self.success)<self.max_keys or key in self.success:self.success[key]=max(stamp,self.success.get(key,stamp))
                else:self.stats['coverage',source,'SOURCE_LIMIT']+=1
        elif phase in {'before','incident','after'}:
            msg=line
            if line.startswith('{'):
                try:
                    item=json.loads(line)
                    msg=' '.join(v for k in ('MESSAGE','message','error','code') if isinstance(v:=item.get(k),str))
                except (ValueError,AttributeError):return
            if PAYMENT.search(msg):return
            for reason in REASONS:
                if not reason.startswith('DRAFT_'):continue
                if re.search(r'\b'+reason+r'\b',msg):self.stats['reason',source,minute(stamp),reason]+=1
            for reason,phrase in TEXT_REASONS:
                if phrase in msg and ('draft' in msg.lower() or 'черновик' in msg.lower()):self.stats['reason',source,minute(stamp),reason]+=1
    def report(self):
        by_status=collections.defaultdict(set)
        for (op,draft,typ,status),(first,last,n) in self.failure.items():
            self.stats['retry',op,status,'distinct_operation_keys']+=1
            self.stats['retry',op,status,'request_count']+=n
            if draft:by_status[status].add(draft)
            if op=='save':
                previous=self.first_success.get((op,draft,typ))
                if previous and previous<first:self.stats['retry',op,status,'prior_ok_before_first_failure']+=1
                if previous and previous<last:self.stats['retry',op,status,'prior_ok_before_last_failure']+=1
                if draft and status in {'403','409'}:
                    for action in ('attach','draft-delete','claim','draft-detail','heartbeat','release'):
                        if any(same==draft and name==action and t>last for (name,same,path_alias),t in self.success.items()):
                            self.stats['retry',op,status,'later_same_draft_'+action]+=1
            if op=='release' and status=='404' and draft:
                previous=self.first_delete.get(draft)
                if previous and previous<first:self.stats['retry',op,status,'delete_ok_before_first_failure']+=1
                if previous and previous==first:self.stats['retry',op,status,'delete_ok_same_second_as_first_failure']+=1
            if self.success.get((op,draft,typ),BEFORE)>last:self.stats['retry',op,status,'later_ok_after_last_failure']+=1
            if self.success.get((op,draft,typ),BEFORE)>first:self.stats['retry',op,status,'later_ok_after_first_failure']+=1
        for status,drafts in by_status.items():self.stats['distinct','all-drafts',status]+=len(drafts)
        # First vs repeated upload refers strictly to first observed in the bounded interval, not lifetime.
        seen=set()
        for stamp,draft,typ,code in sorted(self.upload_events,key=lambda x:x[0]):
            key=(draft,typ)
            first=key not in seen
            seen.add(key)
            if START<=stamp<END:self.stats['uploads','first_observed' if first else 'repeat_observed',code]+=1
        return [list(k)+[v] for k,v in sorted(self.stats.items()) if v]
    def run(self):
        for source,base in [('nginx','/var/log/nginx/access.log'),('nginx_error','/var/log/nginx/error.log'),
                            ('backend_file','/var/log/reestr/backend.log'),('backend_error_file','/var/log/reestr/backend-error.log')]:
            for suffix in ('','.1','.2.gz'):self.file(source,base+suffix)
        self.journal('backend_journal','reestr-backend')
        return self.report()

def validate(rows):
    if not isinstance(rows,list) or not 1<=len(rows)<=20000:raise ValueError()
    minutes={f'{h:02}:{m:02}' for h in range(3,13) for m in range(60)}
    seen=set()
    for row in rows:
        k,*fields,count=row
        if type(count) is not int or not 0<count<10000000:raise ValueError()
        if k=='coverage' and len(fields)==2 and fields[0] in SOURCES and fields[1] in META|COVERAGE:pass
        elif k=='http' and len(fields)==4 and fields[0] in minutes and fields[1] in OPS and fields[2] in {'GET','POST','PUT','PATCH','DELETE','OPTIONS','HEAD'} and fields[3] in FAILS|{'ok','other'}:pass
        elif k=='reason' and len(fields)==3 and fields[0] in SOURCES-{'nginx'} and fields[1] in minutes and fields[2] in REASONS:pass
        elif k=='retry' and len(fields)==3 and fields[0] in OPS and fields[1] in FAILS and fields[2] in {'distinct_operation_keys','request_count','later_ok_after_last_failure','later_ok_after_first_failure','prior_ok_before_first_failure','prior_ok_before_last_failure','delete_ok_before_first_failure','delete_ok_same_second_as_first_failure'}|{'later_same_draft_'+x for x in ('attach','draft-delete','claim','draft-detail','heartbeat','release')}:pass
        elif k=='distinct' and len(fields)==2 and fields[0]=='all-drafts' and fields[1] in FAILS:pass
        elif k=='uploads' and len(fields)==2 and fields[0] in {'first_observed','repeat_observed'} and fields[1] in FAILS|{'ok','other'}:pass
        else:raise ValueError()
        key=tuple(row[:-1])
        if key in seen:raise ValueError()
        seen.add(key)
    if ('coverage','nginx','SOURCE_FOUND') not in seen:raise ValueError()
    return rows

def selftest():
    c=Incident();c.point('SOURCE_FOUND','nginx',1)
    def scan(time,method,route,code):
        c.scan(f'CLIENT_PRIVATE [30/Dec/2026:{time} +0500] "{method} /api/v1/{route} HTTP/1.1" {code} 0','nginx')
    scan('12:17:01','PUT','inspection-drafts/FAKE?fixture=secret',409)
    scan('12:17:02','PUT','inspection-drafts/FAKE',200)
    scan('12:17:03','PUT','inspection-drafts/FAKE',409)
    scan('12:17:04','POST','inspection-drafts/FAKE/claim',200)
    scan('13:17:02','GET','inspection-drafts/OTHER',404)
    scan('14:17:05','GET','inspection-drafts/OTHER',200)
    scan('13:17:03','POST','inspection-drafts/FAKE/release',403)
    scan('13:17:04','POST','inspection-drafts/FAKE/release',200)
    scan('13:17:05','POST','inspection-drafts/FAKE/files/PRIVATEPIC',404)
    scan('13:17:06','PATCH','inspections/FAKE/status',403)
    scan('13:17:07','DELETE','inspection-drafts/THIRD',403)
    scan('13:17:08','GET','inspection-drafts/THIRD',200)
    scan('12:16:59','PUT','inspection-drafts/FAKE',200)
    scan('12:17:05','DELETE','inspection-drafts/FOURTH',200)
    scan('12:17:06','POST','inspection-drafts/FOURTH/release',404)
    scan('12:17:07','DELETE','inspection-drafts/FIFTH',200)
    scan('12:17:07','POST','inspection-drafts/FIFTH/release',404)
    c.scan('{"time":"2026-12-30T07:17:03Z","message":"DRAFT_IN_USE sample private"}','backend_file')
    rows=validate(c.report())
    assert ['http','07:17','save','PUT','409',2] in rows
    assert ['retry','save','409','later_ok_after_first_failure',1] in rows
    assert ['retry','save','409','prior_ok_before_first_failure',1] in rows
    assert ['retry','save','409','later_same_draft_claim',1] in rows
    assert ['retry','release','404','delete_ok_before_first_failure',1] in rows
    assert ['retry','release','404','delete_ok_same_second_as_first_failure',1] in rows
    assert ['retry','save','409','later_ok_after_last_failure',1] not in rows
    assert ['retry','draft-detail','404','later_ok_after_last_failure',1] in rows
    assert ['retry','release','403','later_ok_after_last_failure',1] in rows
    assert ['retry','draft-delete','403','later_ok_after_last_failure',1] not in rows
    assert not any('draft-file-upload' in row or 'inspection-status' in row for row in rows)
    assert ['reason','backend_file','07:17','DRAFT_IN_USE',1] in rows
    assert all(v not in json.dumps(rows) for v in ('secret','FAKE','CLIENT_PRIVATE','OTHER','THIRD','PRIVATEPIC'))
    try:validate(rows+[['http','07:17','FAKE','POST','ok',1]])
    except ValueError:pass
    else:raise AssertionError()
    print('aggregate/privacy/correlation selftest passed')
if __name__=='__main__':
    try:
        if sys.argv[1:]==['--selftest']:selftest()
        elif sys.argv[1:]==['--validate']:print(json.dumps(validate(json.loads(sys.stdin.read(2*1024*1024)))))
        elif not sys.argv[1:]:print(json.dumps(validate(Incident().run())))
        else:raise ValueError()
    except Exception:
        print('Aggregate collection/validation failed; no raw output',file=sys.stderr)
        sys.exit(1)
