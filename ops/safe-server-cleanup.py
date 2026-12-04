import os,re,json,subprocess,shutil,sys,fcntl,time
from pathlib import Path
apply='--apply' in sys.argv
root=Path('/opt/reestr/backups')
def command(args):
 r=subprocess.run(args,capture_output=True,text=True,timeout=120)
 print(json.dumps({'command':args[0:3],'code':r.returncode,'output':r.stdout[-8000:],'error':r.stderr[-1000:]}),flush=True)
 if r.returncode:raise RuntimeError('Command failed')
 return r.stdout
def regular(p):return p.exists() and not p.is_symlink()
def bytes_used(p):
 return int(subprocess.check_output(['du','-sb',str(p)],text=True).split()[0])
entries=sorted([p for p in root.iterdir() if regular(p)],key=lambda p:p.name,reverse=True)
stamp=re.compile(r'\d{8}T\d{6}Z')
full=[p for p in entries if p.is_dir() and stamp.fullmatch(p.name) and (p/'storage.tar.gz').is_file()]
if len(full)<2:raise RuntimeError('Two full snapshots must remain')
db=[p for p in entries if p.is_dir() and stamp.fullmatch(p.name) and (p/'postgres.dump').is_file() and not (p/'storage.tar.gz').exists()]
web=[p for p in entries if re.fullmatch(r'web-\d{8}T\d{6}Z-[a-f0-9]+\.tar\.gz',p.name) and p.is_file()]
if len(db)<2 or len(web)<2:raise RuntimeError('Two recent DB and web checkpoints required')
for p in db[:2]:command(['pg_restore','--list',str(p/'postgres.dump')])
for p in web[:2]:command(['gzip','-t',str(p)])
remove=[]
for p in db[2:]:
 if all(c.name in ['postgres.dump','manifest.json'] and not c.is_symlink() for c in p.iterdir()):remove.append(p)
remove+=web[2:]
remove+=[p for p in entries if p.is_file() and re.fullmatch(r'(?:web|backend|admin)-\d{8}-\d{6}\.tgz',p.name)]
for prefix in ['backend-patch-','admin-patch-']:
 group=[p for p in entries if re.fullmatch(re.escape(prefix)+r'\d{8}T\d{6}Z',p.name) and p.is_dir()]
 remove+=group[2:]
for name in ['web.prev','web.bak.20260925154917']:
 p=Path('/opt/reestr/app/build')/name
 if p.is_dir() and not p.is_symlink():remove.append(p)
for name in ['/root/.cache/prisma','/root/.cache/prisma-nodejs','/root/.npm/_cacache','/tmp/jest_0']:
 p=Path(name)
 if regular(p):remove.append(p)
plan=[{'path':str(p),'bytes':bytes_used(p)} for p in remove]
print(json.dumps({'action':'apply' if apply else 'plan','keepFull':[p.name for p in full],'keepDB':[p.name for p in db[:2]],'keepWeb':[p.name for p in web[:2]],'remove':plan,'candidateBytes':sum(p['bytes'] for p in plan)}),flush=True)
command(['df','-B1','/'])
command(['free','-m'])
command(['docker','system','df'])
if not apply:sys.exit(0)
lock=open('/run/lock/reestr-backup.lock','a')
fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
for p in remove:
 if p.is_symlink():raise RuntimeError('Symlink changed during cleanup')
 if p.is_dir():shutil.rmtree(p)
 else:p.unlink()
 print(json.dumps({'removed':str(p)}),flush=True)
command(['apt-get','clean'])
command(['docker','image','prune','-af','--filter','until=48h'])
command(['journalctl','--rotate'])
command(['journalctl','--vacuum-size=256M'])
# Keep future system journals bounded; application and database are untouched.
config=Path('/etc/systemd/journald.conf.d/90-reestr-retention.conf')
config.parent.mkdir(parents=True,exist_ok=True)
if config.exists():
 prior=root/'journald-retention-before-cleanup.conf'
 if not prior.exists():shutil.copy2(config,prior)
config.write_text('[Journal]\nSystemMaxUse=256M\nRuntimeMaxUse=128M\nMaxRetentionSec=14day\n')
command(['systemctl','restart','systemd-journald'])
command(['df','-B1','/'])
command(['free','-m'])
command(['docker','system','df'])
command(['journalctl','--disk-usage'])
command(['systemctl','is-active','reestr-backend','reestr-admin','nginx','redis-server'])
command(['curl','-fsS','--max-time','15','http://127.0.0.1:3000/api/v1/health'])
