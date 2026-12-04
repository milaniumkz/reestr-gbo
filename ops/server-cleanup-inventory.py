import subprocess,json,os
from pathlib import Path
def run(label,args):
 p=subprocess.run(args,capture_output=True,text=True,timeout=90)
 print(json.dumps({'section':label,'code':p.returncode,'data':p.stdout[:18000],'error':p.stderr[:500]}),flush=True)
run('disk',['df','-h','/'])
run('memory',['free','-m'])
for path in ['/opt/reestr/backups','/opt/reestr/releases','/opt/reestr/app/build','/root/.cache','/root/.npm','/var/cache','/var/log','/tmp']:
 if Path(path).exists():run(path,['du','-h','--max-depth=1',path])
run('docker',['docker','system','df'])
run('journals',['journalctl','--disk-usage'])
for directory in ['backups','releases']:
 base=Path('/opt/reestr')/directory
 for p in sorted(base.iterdir()):
  item={'section':'entry','kind':directory,'name':p.name,'symlink':p.is_symlink(),'mtime':p.stat().st_mtime}
  if (p/'manifest.json').is_file():
   try:item['manifest']=json.loads((p/'manifest.json').read_text())
   except Exception:pass
  print(json.dumps(item),flush=True)
run('apks',['find','/opt/reestr/app','/opt/reestr/releases','/tmp','-type','f','(','-name','*.apk','-o','-name','*.aab',')','-printf','%s %p\n'])
