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


START=dt.datetime(2026,12,19,5,tzinfo=UTC)
END=START+dt.timedelta(hours=3)
STOP=END+dt.timedelta(hours=1)
STATUS={400,502}
KINDS={'list','create','legacy-save','location','moderation','certificate-number','detail','status','data','readiness','photos','quality','delete','other'}
ACCESS=re.compile(r'"(GET|POST|PUT|PATCH|DELETE|OPTIONS|HEAD) ([^ "]+) HTTP/[0-9.]+" ([0-9]{3})\b')
ENTITY=re.compile(r'^/api/v1/inspections/([A-Za-z0-9_-]{1,128})(?:/([A-Za-z0-9_/-]{1,160}))?$')
def operation(method,path):
    if path=='/api/v1/inspections':return {'GET':'list','POST':'create'}.get(method,'other'),None
    if path=='/api/v1/inspections/draft-save':return 'legacy-save',None
    if path=='/api/v1/inspections/location/resolve':return 'location',None
    if path.startswith('/api/v1/inspections/photo-moderation/'):return 'moderation',None
    if path.startswith('/api/v1/inspections/certificate-number/'):return 'certificate-number',None
    m=ENTITY.fullmatch(path)
    if m:
        tail=m[2] or ''
        kind={'':'delete' if method=='DELETE' else 'detail','status':'status','data':'data','admin-data':'data','review-data':'data','readiness':'readiness','photos':'photos','location/resolve':'location','quality-review/claim':'quality','quality-review/release':'quality'}.get(tail,'photos' if tail.startswith('photos/') else 'other')
        return kind, (method,path) if method in ('PATCH','PUT','POST','DELETE') and kind!='other' else None
    if path.startswith('/api/v1/inspections/'):return 'other',None
    return None,None
class Inspect(Observer):
    def __init__(self):
        super().__init__(now=STOP)
        self.since=START
        self.stats=collections.Counter()
        self.bad={}
        self.ok={}
    def point(self,code,component,count):
        if component=='nginx' and code in {'SOURCE_FOUND','SOURCE_MISSING','SOURCE_READ_FAILED','SOURCE_LIMIT'}:
            self.stats['coverage',code]+=count
    def scan(self,line,source):
        stamp=event_time(line)
        if stamp is None:return
        if not START<=stamp<STOP:return
        self.stats['coverage','in_window']+=1
        if PAYMENT.search(line):return
        m=ACCESS.search(line)
        if not m:return
        status=int(m[3])
        kind,entity=operation(m[1],m[2].split('?',1)[0].rstrip('/'))
        if kind is None:return
        if stamp<END and status in STATUS:
            self.stats['http',stamp.strftime('%H:%M'),kind,status]+=1
            if entity:
                k=(kind,entity)
                self.bad[k]=max(self.bad.get(k,stamp),stamp)
        if 200<=status<300 and entity:
            if len(self.ok)>60000:raise ValueError('scope bounds')
            k=(kind,entity)
            self.ok[k]=max(self.ok.get(k,stamp),stamp)
    def run(self):
        for suffix in ('','.1','.2.gz'):
            self.file('nginx','/var/log/nginx/access.log'+suffix)
        return self.report()
    def report(self):
        report=self.stats.copy()
        for key,stamp in self.bad.items():
            report['retry',key[0],'distinct_eligible']+=1
            if self.ok.get(key,START)>stamp:
                report['retry',key[0],'later_same_path_and_method_2xx']+=1
        return [list(k)+[n] for k,n in sorted(report.items())]
def validate_inspect(rows):
    if not isinstance(rows,list) or not 1<=len(rows)<=6000:raise ValueError()
    allowed_minutes={f'{h:02}:{m:02}' for h in range(5,8) for m in range(60)}
    seen=set()
    for row in rows:
        if not isinstance(row,list) or len(row)<3:raise ValueError()
        kind,*fields,count=row
        if type(count) is not int or not 0<count<10000000:raise ValueError()
        if kind=='coverage' and len(fields)==1 and fields[0] in {'SOURCE_FOUND','SOURCE_MISSING','SOURCE_READ_FAILED','SOURCE_LIMIT','in_window'}:pass
        elif kind=='http' and len(fields)==3 and fields[0] in allowed_minutes and fields[1] in KINDS and fields[2] in STATUS:pass
        elif kind=='retry' and len(fields)==2 and fields[0] in KINDS and fields[1] in {'distinct_eligible','later_same_path_and_method_2xx'}:pass
        else:raise ValueError()
        key=tuple(row[:-1])
        if key in seen:raise ValueError()
        seen.add(key)
    if ('coverage','SOURCE_FOUND') not in seen or ('coverage','in_window') not in seen:raise ValueError()
    return rows
def selftest_inspect():
    x=Inspect();x.point('SOURCE_FOUND','nginx',1)
    for m,path,status,stamp in [
        ('GET','/api/v1/inspections?key=DONTEMIT',400,'11:06:00'),
        ('PATCH','/api/v1/inspections/synthetic-id/status',502,'11:06:01'),
        ('GET','/api/v1/inspections/synthetic-id/status',200,'11:06:02'),
        ('POST','/api/v1/payments',400,'11:06:03'),
        ('PATCH','/api/v1/inspections/synthetic-id/status',200,'13:06:09'),
        ('PATCH','/api/v1/inspections/synthetic-other/status',400,'13:06:10'),
    ]:
        x.scan(f'client [19/Dec/2026:{stamp} +0500] "{m} {path} HTTP/1.1" {status} 42','nginx')
    rows=validate_inspect(x.report())
    assert ['http','06:06','list',400,1] in rows
    assert ['http','06:06','status',502,1] in rows
    assert ['retry','status','later_same_path_and_method_2xx',1] in rows
    assert all(s not in json.dumps(rows) for s in ('DONTEMIT','synthetic','client','payments','13:06'))
    try:validate_inspect(rows+[['http','06:06','secretthing',400,1]])
    except ValueError:pass
    else:raise AssertionError()
if __name__=='__main__':
    try:
        if sys.argv[1:]==['--selftest']:selftest_inspect()
        elif sys.argv[1:]==['--validate']:print(json.dumps(validate_inspect(json.loads(sys.stdin.read(300000)))))
        elif not sys.argv[1:]:print(json.dumps(validate_inspect(Inspect().run())))
        else:raise ValueError()
    except Exception:
        print('Aggregate collection/validation failed; no raw output',file=sys.stderr)
        sys.exit(1)
