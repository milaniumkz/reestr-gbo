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


class Unverifiable(Exception):
    pass


def scan(path, now):
    cutoff = now - LOOKBACK
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, 'rb') as fh:
        info = os.fstat(fh.fileno())
        if not stat.S_ISREG(info.st_mode):
            raise Unverifiable()
        offset = max(0, info.st_size - MAX_FILE)
        fh.seek(offset)
        if offset:
            # Discard only the first possibly partial record of the fixed tail.
            discarded = fh.readline(MAX_LINE+1)
            if len(discarded) > MAX_LINE or not discarded.endswith(b'\n'):
                raise Unverifiable()
        data = fh.read(MAX_FILE+1)
        if len(data) > MAX_FILE or (data and not data.endswith(b'\n')):
            raise Unverifiable()
    oldest = None
    parsed_requests = 0
    newest = None
    active = 0
    for line in data.splitlines():
        if not line:
            continue
        if len(line) > MAX_LINE:
            raise Unverifiable()
        line = line.decode('utf-8', 'replace')
        match = TIMESTAMP.search(line)
        if not match:
            raise Unverifiable()
        try:
            stamp = dt.datetime.strptime(match[1], '%d/%b/%Y:%H:%M:%S %z').astimezone(UTC)
        except ValueError:
            raise Unverifiable() from None
        if stamp > now + FUTURE_LIMIT:
            raise Unverifiable()
        oldest = stamp if oldest is None else min(oldest, stamp)
        req = REQUEST.search(line)
        if not req:
            if stamp >= cutoff:
                raise Unverifiable()
            continue
        newest = stamp if newest is None else max(newest,stamp)
        parsed_requests += 1
        if stamp >= cutoff and req[1] in MUTATION and INSPECTION_ROUTE.match(req[2].split('?', 1)[0]):
            active += 1
    if data and not parsed_requests:
        raise Unverifiable()
    return oldest, newest, active


def observe(paths=PATHS, now=None):
    """Return fixed code plus count; never return raw routes, IDs or log text."""
    now = now or dt.datetime.now(UTC)
    oldest = None
    newest = None
    active = 0
    try:
        for path in paths:
            point, fresh, count = scan(path, now)
            active += count
            if active:
                return 'ACTIVE_INSPECTIONS', active
            if point is not None:
                oldest = point if oldest is None else min(oldest, point)
            if fresh is not None:newest = fresh if newest is None else max(newest,fresh)
            if oldest is not None and oldest <= now - LOOKBACK:
                if newest is None or newest < now - FRESHNESS:
                    return 'COVERAGE_UNVERIFIED', 0
                return 'QUIET_WINDOW', 0
        return 'COVERAGE_UNVERIFIED', 0
    except (OSError, ValueError, Unverifiable):
        return 'COVERAGE_UNVERIFIED', 0



# Query only aggregate active lease/transaction counts and database size.
# No names, identifiers, connection strings, raw logs or user data exported.
def database_status():
    file='/opt/reestr/app/backend/.env'
    with open(file,'r',encoding='utf-8') as f:
        lines=[line.split('=',1)[1].strip() for line in f if line.startswith('DATABASE_URL=')]
    if len(lines)!=1:raise Unverifiable()
    value=shlex.split(lines[0],comments=True,posix=True)
    if len(value)!=1:raise Unverifiable()
    parsed=urllib.parse.urlsplit(value[0])
    name=urllib.parse.unquote(parsed.path[1:])
    if parsed.hostname not in ('localhost','127.0.0.1') or not re.fullmatch('[A-Za-z0-9_]+',name):raise Unverifiable()
    port=parsed.port or 5432
    sql="""BEGIN READ ONLY;
SET LOCAL statement_timeout='5s';
SELECT count(*) FROM "InspectionDraftLease" WHERE "expiresAt" > CURRENT_TIMESTAMP;
SELECT count(*) FROM pg_stat_activity WHERE datname=current_database() AND pid<>pg_backend_pid() AND backend_type='client backend' AND state IN ('active','idle in transaction','idle in transaction (aborted)');
SELECT pg_database_size(current_database());
ROLLBACK;"""
    r=subprocess.run(['runuser','-u','postgres','--','psql','-h','/var/run/postgresql','-p',str(port),'-d',name,'-X','-q','-A','-t','-v','ON_ERROR_STOP=1','-c',sql],stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,timeout=10,check=True,text=True,env={'PATH':'/usr/sbin:/usr/bin:/sbin:/bin','LC_ALL':'C'},cwd='/')
    vals=r.stdout.strip().splitlines()
    if len(vals)!=3 or not all(re.fullmatch(r'[0-9]+',x) for x in vals):raise Unverifiable()
    return [int(x) for x in vals]

def fixed_marker(path):
    fd=os.open(path,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK)
    with os.fdopen(fd,'rb') as f:
        if not stat.S_ISREG(os.fstat(f.fileno()).st_mode):raise Unverifiable()
        sha=f.read(101).decode('ascii').strip()
        if not re.fullmatch(r'[a-f0-9]{40}',sha):raise Unverifiable()
        return sha

def size(path):
    r=subprocess.run(['du','-sb','--',path],stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,text=True,timeout=20,check=True,env={'PATH':'/usr/sbin:/usr/bin:/sbin:/bin','LC_ALL':'C'})
    first=r.stdout.split()[0]
    if not re.fullmatch('[0-9]+',first):raise Unverifiable()
    return int(first)

def available(path):
    st=os.statvfs(path);return st.f_bavail*st.f_frsize

def preflight(expected_backend,expected_web):
    result={'state':'COVERAGE_UNVERIFIED','mutation_requests':0,'active_leases':None,'active_db_transactions':None,'free_bytes':None,'required_bytes':None,'backend':None,'web':None}
    try:
        result['backend']=fixed_marker('/opt/reestr/app/VERSION')
        result['web']=fixed_marker('/opt/reestr/app/build/web/frontend-commit.txt')
        if result['backend']!=expected_backend or result['web']!=expected_web:
            result['state']='VERSION_CHANGED';return result
        subprocess.run(['systemctl','is-active','--quiet','nginx','reestr-backend'],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=8,check=True)
        subprocess.run(['curl','-fsS','--max-time','8','--resolve','ersigbo.kz:443:127.0.0.1','https://ersigbo.kz/api/v1/health'],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=10,check=True)
        code,n=observe();result['mutation_requests']=n
        if code!='QUIET_WINDOW':
            result['state']=code;return result
        leases,active,dbsize=database_status()
        result['active_leases']=leases;result['active_db_transactions']=active
        if leases or active:
            result['state']='ACTIVE_LEASES_OR_TRANSACTIONS';return result
        app='/opt/reestr/app';backup='/opt/reestr/backups'
        codebytes=size(app+'/backend/src')+size(app+'/backend/dist')
        webbytes=size(app+'/build/web')
        result['free_bytes']=min(available(app),available(backup),available('/tmp'))
        # Headroom is intentionally conservative; no storage/media scans.
        result['required_bytes']=2*1024**3+2*dbsize+3*codebytes+3*webbytes
        if result['free_bytes']<result['required_bytes']:
            result['state']='INSUFFICIENT_DISK';return result
        result['state']='QUIET_WINDOW';return result
    except Exception:
        return result

if __name__=='__main__':
    if len(sys.argv)!=3 or not all(re.fullmatch(r'[a-f0-9]{40}',s) for s in sys.argv[1:]):
        print('INVALID_GATE_EXPECTATION',file=sys.stderr);sys.exit(1)
    r=preflight(*sys.argv[1:])
    print(json.dumps(r,separators=(',',':')),flush=True)
    sys.exit(0 if r['state']=='QUIET_WINDOW' else 2)
