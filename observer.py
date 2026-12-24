import json,os,re,stat,subprocess,sys
SHA=re.compile(r'^[a-f0-9]{40}$')
def fixed(path):
    fd=os.open(path,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK)
    with os.fdopen(fd,'rb') as f:
        if not stat.S_ISREG(os.fstat(f.fileno()).st_mode):raise ValueError()
        s=f.read(101).decode('ascii').strip()
        if not SHA.fullmatch(s):raise ValueError()
        return s

def observe():
    state=subprocess.run(['systemctl','show','reestr-backend','--property=ActiveState,NRestarts'],env={'PATH':'/usr/sbin:/usr/bin:/sbin:/bin','LC_ALL':'C'},check=True,capture_output=True,text=True,timeout=10)
    props=dict(x.split('=',1) for x in state.stdout.splitlines() if '=' in x)
    return validate({'backend_source_marker':fixed('/opt/reestr/app/VERSION'),'web_source_marker':fixed('/opt/reestr/app/build/web/frontend-commit.txt'),'state':props.get('ActiveState'),'restarts':int(props.get('NRestarts','-1'))})

def validate(r):
    if type(r) is not dict or set(r)!={'backend_source_marker','web_source_marker','state','restarts'}:raise ValueError()
    if not all(isinstance(r[k],str) and SHA.fullmatch(r[k]) for k in ('backend_source_marker','web_source_marker')):raise ValueError()
    if r['state'] not in {'active','inactive','failed','activating','deactivating','reloading'} or type(r['restarts']) is not int or not 0<=r['restarts']<1000000:raise ValueError()
    return r

try:
    if sys.argv[1:]==['--validate']:print(json.dumps(validate(json.loads(sys.stdin.read(2000)))))
    elif sys.argv[1:]==['--selftest']:
        assert validate({'backend_source_marker':'a'*40,'web_source_marker':'b'*40,'state':'active','restarts':0})
        try:validate({'backend_source_marker':'private','web_source_marker':'b'*40,'state':'active','restarts':0})
        except ValueError:pass
        else:raise AssertionError()
        print('fixed release marker validation passed')
    elif not sys.argv[1:]:print(json.dumps(observe()))
    else:raise ValueError()
except Exception:
    print('fixed release marker collection failed; no raw output',file=sys.stderr)
    sys.exit(1)
