#!/usr/bin/env python3
"""Deny backend publication while inspection writes/heartbeats are active.

Read-only, aggregate output; this gate is not a zero-downtime guarantee.
It is deliberately fail-closed when recent log coverage cannot be verified.
"""
import datetime as dt
import os
import re
import stat

UTC = dt.timezone.utc
LOOKBACK = dt.timedelta(minutes=5)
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
            continue
        parsed_requests += 1
        if stamp >= cutoff and req[1] in MUTATION and INSPECTION_ROUTE.match(req[2].split('?', 1)[0]):
            active += 1
    if data and not parsed_requests:
        raise Unverifiable()
    return oldest, active


def observe(paths=PATHS, now=None):
    """Return fixed code plus count; never return raw routes, IDs or log text."""
    now = now or dt.datetime.now(UTC)
    oldest = None
    active = 0
    try:
        for path in paths:
            point, count = scan(path, now)
            active += count
            if active:
                return 'ACTIVE_INSPECTIONS', active
            if point is not None:
                oldest = point if oldest is None else min(oldest, point)
            if oldest is not None and oldest <= now - LOOKBACK:
                return 'QUIET_WINDOW', 0
        return 'COVERAGE_UNVERIFIED', 0
    except (OSError, ValueError, Unverifiable):
        return 'COVERAGE_UNVERIFIED', 0


if __name__ == '__main__':
    code, count = observe()
    print(f'BACKEND_PATCH_IDLE_GATE={code} inspection_mutation_requests={count}', flush=True)
    raise SystemExit(0 if code == 'QUIET_WINDOW' else 1)
