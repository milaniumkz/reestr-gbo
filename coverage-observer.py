#!/usr/bin/env python3
"""Deny backend publication while inspection writes/heartbeats are active.

Read-only, aggregate output; this gate is not a zero-downtime guarantee.
It is deliberately fail-closed when recent log coverage cannot be verified.
"""
import datetime as dt
import os
import re
import stat
import subprocess
import urllib.parse
import shlex
import json
import sys

UTC = dt.timezone.utc
LOOKBACK = dt.timedelta(minutes=5)
FRESHNESS = dt.timedelta(seconds=90)
FUTURE_LIMIT = dt.timedelta(minutes=2)
MAX_FILE = 2 * 1024 * 1024
MAX_LINE = 64 * 1024
PATHS = ('/var/log/nginx/access.log', '/var/log/nginx/access.log.1')
TIMESTAMP = re.compile(r'\[(\d{2}/[A-Za-z]{3}/\d{4}:\d{2}:\d{2}:\d{2} [+-]\d{4})\]')
REQUEST = re.compile(r'"(GET|POST|PUT|PATCH|DELETE|HEAD|OPTIONS) ([^ "\s]+) HTTP/[\d.]+"\s+\d{3}\b')
INSPECTION_ROUTE = re.compile(r'^/api/v1/(?:inspection-drafts|inspections)(?:/|$)')
MUTATION = frozenset(('POST', 'PUT', 'PATCH', 'DELETE'))


import collections
REFERENCE=dt.datetime(2026,12,25,13,7,31,tzinfo=UTC)
REQUEST_FIELD=re.compile(r'\]\s+"([^"]*)"\s+(\d{3})\b')
REASONS={'OPEN_FAILED','NOT_REGULAR','TAIL_PARTIAL_FIRST','TAIL_LIMIT','TAIL_PARTIAL_LAST','LINE_TOO_LONG','TIMESTAMP_MISSING','TIMESTAMP_INVALID','FUTURE_RECORD','RECENT_REQUEST_UNPARSED','NO_PARSED_REQUESTS','NO_WINDOW_OLDEST','STALE_FRESHNESS','ACTIVE_INSPECTIONS','QUIET_WINDOW','FRESHNESS_UNKNOWN_DUE_NEW_ROWS'}
UNPARSED={'EMPTY_OR_DASH','KNOWN_METHOD_BAD_SYNTAX','UNSUPPORTED_METHOD','REQUEST_FIELD_MISSING','OTHER_BAD_SYNTAX'}
STATUS_GROUPS={'400','408','414','431','444','499','other4xx','2xx','3xx','5xx','other'}
METHODS={'GET','POST','PUT','PATCH','DELETE','HEAD','OPTIONS'}
def status_group(n):
 if n in (400,408,414,431,444,499):return str(n)
 if 200<=n<300:return '2xx'
 if 300<=n<400:return '3xx'
 if 400<=n<500:return 'other4xx'
 if 500<=n<600:return '5xx'
 return 'other'
def kind(line):
 m=REQUEST_FIELD.search(line)
 if not m:return 'REQUEST_FIELD_MISSING','other',False
 field=m[1].strip();status=status_group(int(m[2]))
 if field in {'','-'}:return 'EMPTY_OR_DASH',status,False
 first=field.split(' ',1)[0]
 maybe_inspection=('/api/v1/inspection-drafts' in field or '/api/v1/inspections' in field)
 if first in METHODS:return 'KNOWN_METHOD_BAD_SYNTAX',status,maybe_inspection
 if re.fullmatch('[A-Z]{2,15}',first):return 'UNSUPPORTED_METHOD',status,maybe_inspection
 return 'OTHER_BAD_SYNTAX',status,maybe_inspection
def read_tail(path):
 try:
  fd=os.open(path,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK)
 except OSError:return None,'OPEN_FAILED'
 try:
  with os.fdopen(fd,'rb') as fh:
   info=os.fstat(fh.fileno())
   if not stat.S_ISREG(info.st_mode):return None,'NOT_REGULAR'
   offset=max(0,info.st_size-MAX_FILE);fh.seek(offset)
   if offset:
    discarded=fh.readline(MAX_LINE+1)
    if len(discarded)>MAX_LINE or not discarded.endswith(b'\n'):return None,'TAIL_PARTIAL_FIRST'
   data=fh.read(MAX_FILE+1)
   if len(data)>MAX_FILE:return None,'TAIL_LIMIT'
   if data and not data.endswith(b'\n'):return None,'TAIL_PARTIAL_LAST'
   return data,None
 except OSError:return None,'OPEN_FAILED'
def scan_data(data,now,historical=False):
 cutoff=now-LOOKBACK
 c=collections.Counter()
 unknown=collections.Counter()
 reason=None;first=None;oldest=None;newest=None;active=0
 def fail(code):
  nonlocal reason
  c['fault_'+code]+=1
  if reason is None:reason=code
 for raw in data.splitlines():
  if not raw:continue
  if len(raw)>MAX_LINE:fail('LINE_TOO_LONG');continue
  line=raw.decode('utf-8','replace')
  m=TIMESTAMP.search(line)
  if not m:fail('TIMESTAMP_MISSING');continue
  try:stamp=dt.datetime.strptime(m[1],'%d/%b/%Y:%H:%M:%S %z').astimezone(UTC)
  except ValueError:fail('TIMESTAMP_INVALID');continue
  # Appended entries did not exist at historical gate time. Omit them;
  # historical result is a replay from current bounded log tail, not a snapshot.
  if historical and stamp>now:
   c['appended_after_reference']+=1;continue
  if stamp>now+FUTURE_LIMIT:fail('FUTURE_RECORD');continue
  oldest=stamp if oldest is None else min(stamp,oldest)
  req=REQUEST.search(line)
  recent=stamp>=cutoff
  if recent:c['recent_total']+=1
  if not req:
   if recent:
    fail('RECENT_REQUEST_UNPARSED')
    t,code,maybe=kind(line)
    unknown[t,code,'possible_inspection' if maybe else 'no_inspection_literal']+=1
   continue
  newest=stamp if newest is None else max(newest,stamp)
  c['parsed_total']+=1
  if recent:c['recent_parsed']+=1
  if recent and req[1] in MUTATION and INSPECTION_ROUTE.match(req[2].split('?',1)[0]):active+=1
 if data and not c['parsed_total'] and not (historical and c['appended_after_reference']):fail('NO_PARSED_REQUESTS')
 return {'reason':reason,'oldest_age_seconds':int((now-oldest).total_seconds()) if oldest else None,'newest_age_seconds':int((now-newest).total_seconds()) if newest else None,'active_parsed_mutations':active,'counts':dict(c),'unparsed_recent':[list(k)+[n] for k,n in sorted(unknown.items())]}
def summarize(records):
 oldest=None;newest=None;active=0
 for r in records:
  if r['reason']:return r['reason']
  active+=r['active_parsed_mutations']
  if active:return 'ACTIVE_INSPECTIONS'
  point=r['oldest_age_seconds'];fresh=r['newest_age_seconds']
  if point is not None:oldest=point if oldest is None else max(oldest,point)
  if fresh is not None:newest=fresh if newest is None else min(newest,fresh)
  if oldest is not None and oldest>=300:
   return 'STALE_FRESHNESS' if newest is None or newest>90 else 'QUIET_WINDOW'
 return 'NO_WINDOW_OLDEST'
def examine(now,historical):
 rows=[]
 for path in PATHS:
  data,error=read_tail(path)
  if error:rows.append({'reason':error,'oldest_age_seconds':None,'newest_age_seconds':None,'active_parsed_mutations':0,'counts':{},'unparsed_recent':[]})
  else:rows.append(scan_data(data,now,historical))
 return {'at':now.strftime('%Y-%m-%dT%H:%M:%SZ'),'gate_log_reason':summarize(rows),'files':rows}
def active_service(name):
 try:
  r=subprocess.run(['systemctl','is-active','--quiet',name],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=5)
  return 'active' if r.returncode==0 else 'not_active'
 except (OSError,subprocess.SubprocessError):return 'unavailable'
def validate(r):
 assert set(r)=={'historical','current','nginx','backend'}
 assert r['nginx'] in {'active','not_active','unavailable'} and r['backend'] in {'active','not_active','unavailable'}
 for phase in ('historical','current'):
  x=r[phase]
  assert set(x)=={'at','gate_log_reason','files'} and re.fullmatch(r'\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ',x['at']) and x['gate_log_reason'] in REASONS and len(x['files'])==2
  for f in x['files']:
   assert set(f)=={'reason','oldest_age_seconds','newest_age_seconds','active_parsed_mutations','counts','unparsed_recent'}
   assert f['reason'] is None or f['reason'] in REASONS
   for k in ('oldest_age_seconds','newest_age_seconds'):assert f[k] is None or (type(f[k]) is int and abs(f[k])<10**9)
   assert type(f['active_parsed_mutations']) is int and 0<=f['active_parsed_mutations']<1000000
   for k,n in f['counts'].items():
    assert k in {'appended_after_reference','recent_total','parsed_total','recent_parsed'}|{'fault_'+s for s in REASONS} and type(n) is int and 0<n<1000000
   for t,code,maybe,n in f['unparsed_recent']:
    assert t in UNPARSED and code in STATUS_GROUPS and maybe in {'possible_inspection','no_inspection_literal'} and type(n) is int and 0<n<1000000
 return r
def selftest():
 def line(sec,req='GET /health HTTP/1.1',status=200):
  stamp=REFERENCE+dt.timedelta(seconds=sec)
  return f'PRIVATE [{stamp:%d/%b/%Y:%H:%M:%S %z}] "{req}" {status} 0\n'.encode()
 a=scan_data(line(-400)+line(-3),REFERENCE,True)
 assert summarize([a])=='QUIET_WINDOW'
 b=scan_data(line(-400)+line(-3,'-',400),REFERENCE,True)
 assert b['reason']=='RECENT_REQUEST_UNPARSED' and b['unparsed_recent']==[['EMPTY_OR_DASH','400','no_inspection_literal',1]]
 c=scan_data(line(-400)+line(-100),REFERENCE,True)
 assert summarize([c])=='STALE_FRESHNESS'
 d=scan_data(line(-400)+line(-3,'POST /api/v1/inspection-drafts/PRIVATE HTTP/1.1'),REFERENCE,True)
 assert summarize([d])=='ACTIVE_INSPECTIONS'
 e=scan_data(line(-400)+line(3,'POST /api/v1/inspection-drafts/PRIVATE HTTP/1.1'),REFERENCE,True)
 assert e['active_parsed_mutations']==0 and e['counts']['appended_after_reference']==1
 assert 'PRIVATE' not in json.dumps([a,b,c,d,e])
try:
 if sys.argv[1:]==['--selftest']:selftest();print('Safe reason and replay fixtures passed')
 elif sys.argv[1:]==['--validate']:print(json.dumps(validate(json.loads(sys.stdin.read(200000))),separators=(',',':')))
 elif not sys.argv[1:]:print(json.dumps(validate({'historical':examine(REFERENCE,True),'current':examine(dt.datetime.now(UTC),False),'nginx':active_service('nginx'),'backend':active_service('reestr-backend')}),separators=(',',':')))
 else:raise ValueError()
except Exception:
 print('COVERAGE_REASON_DIAGNOSTIC_UNAVAILABLE',file=sys.stderr);sys.exit(1)
