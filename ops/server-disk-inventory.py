#!/usr/bin/env python3
"""Read-only inventory. Emit paths, sizes and counts; never document contents."""
import os,json,subprocess,collections,heapq,datetime,shutil

def emit(kind,data):print(json.dumps({'section':kind,'data':data},ensure_ascii=False),flush=True)
def command(kind,args):
 p=subprocess.run(args,stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True)
 emit(kind,{'output':p.stdout,'errors':p.stderr[:1200],'returncode':p.returncode})

emit('time',datetime.datetime.now(datetime.timezone.utc).isoformat())
command('filesystem',['df','-B1','-T','/'])
command('inodes',['df','-i','/'])
command('root_directories',['du','-x','-B1','--max-depth=1','/'])
for path in ['/opt/reestr','/opt/reestr/storage','/opt/reestr/storage/private','/opt/reestr/backups','/opt/reestr/app','/opt/reestr/app/build','/opt/reestr/app/backend','/opt/reestr/app/admin','/opt/reestr/releases','/var/lib','/var/log','/root','/root/.cache','/tmp','/opt','/home']:
 if os.path.isdir(path):command('directory:'+path,['du','-x','-B1','--max-depth=1',path])
command('journal',['journalctl','--disk-usage'])
command('deleted_open_files',['sh','-c','command -v lsof >/dev/null && lsof +L1 -nP 2>/dev/null | head -n 25 || true'])
root='/opt/reestr/storage';counts=collections.Counter();sizes=collections.Counter();groups=collections.Counter();groupcounts=collections.Counter();largest=[]
for directory,_,files in os.walk(root,followlinks=False):
 for name in files:
  p=os.path.join(directory,name)
  if os.path.islink(p):continue
  try:s=os.stat(p).st_size
  except OSError:continue
  ext=os.path.splitext(name)[1].lower() or '[no extension]';counts[ext]+=1;sizes[ext]+=s
  parts=os.path.relpath(p,root).split(os.sep);g='/'.join(parts[:2]) if parts[0] in ['private','inspections'] and len(parts)>2 else parts[0]
  groups[g]+=s;groupcounts[g]+=1
  entry=(s,p)
  if len(largest)<15:heapq.heappush(largest,entry)
  elif entry>largest[0]:heapq.heapreplace(largest,entry)
emit('storage_extensions',[{'extension':k,'files':counts[k],'bytes':v} for k,v in sizes.most_common()])
emit('storage_groups',[{'group':k,'files':groupcounts[k],'bytes':v} for k,v in groups.most_common(20)])
emit('storage_largest',[{'path':p,'bytes':s} for s,p in sorted(largest,reverse=True)])
# Package inventory on the host filesystem; includes current app and releases.
command('mobile_packages',['find','/','-xdev','-type','f','(','-iname','*.apk','-o','-iname','*.aab','-o','-iname','*.ipa',')','-printf','%s %p\n'])
backups='/opt/reestr/backups';items=[]
for name in sorted(os.listdir(backups)):
 p=os.path.join(backups,name)
 if os.path.islink(p):continue
 if os.path.isdir(p):
  fs=[]
  for n in os.listdir(p):
   fp=os.path.join(p,n)
   if os.path.isfile(fp):fs.append({'name':n,'bytes':os.stat(fp).st_size})
  item={'name':name,'files':fs}
  manifest=os.path.join(p,'manifest.json')
  if os.path.isfile(manifest):
   try:item['manifest']=json.load(open(manifest))
   except Exception:item['manifest']='unreadable'
  items.append(item)
 else:items.append({'name':name,'bytes':os.stat(p).st_size})
emit('backup_files',items)
# Read-only PostgreSQL metadata, no rows or authentication secrets.
p=subprocess.run(['runuser','-u','postgres','--','psql','-At','-c',"SELECT datname,pg_database_size(oid) FROM pg_database WHERE NOT datistemplate ORDER BY 2 DESC"],capture_output=True,text=True)
emit('postgres_databases',{'output':p.stdout,'error':p.stderr[:500]})
for line in p.stdout.splitlines():
 name,sep,size=line.rpartition('|')
 if not sep or name=='postgres':continue
 command('postgres_tables:'+name,['runuser','-u','postgres','--','psql','-d',name,'-At','-c',"SELECT schemaname,relname,pg_total_relation_size(relid) FROM pg_stat_user_tables ORDER BY 3 DESC LIMIT 20"])
if shutil.which('docker'):command('docker_disk',['docker','system','df'])
command('timers',['systemctl','list-timers','--all','--no-pager','reestr*'])
emit('web_files',[{'name':n,'bytes':os.stat('/opt/reestr/app/build/web/'+n).st_size} for n in os.listdir('/opt/reestr/app/build/web') if os.path.isfile('/opt/reestr/app/build/web/'+n)])

for path in ['/opt/reestr/storage/ersi-gbo','/opt/reestr/storage/private/identity','/opt/reestr/app/build/web','/opt/reestr/app/tech','/var/cache','/var/lib/containerd','/var/lib/postgresql','/opt/reestr/app/Новая папка','/opt/reestr/app/tmp']:
 if os.path.isdir(path):command('detail:'+path,['du','-x','-B1','--max-depth=1',path])
if shutil.which('docker'):
 command('docker_detail',['docker','system','df','-v'])
 command('docker_containers',['docker','ps','-a','--format','{{.Names}}|{{.Image}}|{{.Status}}'])
command('active_app_services',['systemctl','show','reestr-backend','reestr-admin','reestr-tech','-p','ActiveState','-p','WorkingDirectory','-p','ExecStart'])
# Scan only small application rollback archives, never read user documents.
archives=[]
import tarfile
for name in sorted(os.listdir('/opt/reestr/backups')):
 path='/opt/reestr/backups/'+name
 if not os.path.isfile(path) or not name.endswith(('.tgz','.tar.gz')) or os.stat(path).st_size>300*1024*1024:continue
 try:
  with tarfile.open(path,'r:gz') as ar:
   packages=[{'name':m.name,'bytes':m.size} for m in ar if m.name.lower().endswith(('.apk','.aab','.ipa'))]
  archives.append({'archive':name,'packages':packages})
 except Exception as e:archives.append({'archive':name,'error':str(e)})
emit('packages_inside_app_archives',archives)
# Reference-only check: classify staged draft files without reading photographs.
query='''SELECT coalesce(json_agg(k),'[]') FROM (
 SELECT e.value->>'objectKey' AS k FROM "InspectionDraft" d CROSS JOIN LATERAL jsonb_each(d.files) e
 UNION SELECT "objectKey" FROM "InspectionPhoto"
 UNION SELECT "objectKey" FROM "Banner"
 UNION SELECT "objectKey" FROM "CertificateImportJob"
) refs WHERE k IS NOT NULL'''
p=subprocess.run(['runuser','-u','postgres','--','psql','-d','ersi_gbo','-At','-c',query],capture_output=True,text=True)
if p.returncode==0:
 refs=set(json.loads(p.stdout));totals=collections.defaultdict(lambda:{'files':0,'bytes':0})
 scan='/opt/reestr/storage/ersi-gbo/inspection-drafts'
 for directory,_,files in os.walk(scan,followlinks=False):
  for name in files:
   path=os.path.join(directory,name)
   if os.path.islink(path):continue
   try:st=os.stat(path)
   except OSError:continue
   key=os.path.relpath(path,'/opt/reestr/storage/ersi-gbo')
   kind='referenced' if key in refs else 'not_in_current_business_references'
   totals[kind]['files']+=1;totals[kind]['bytes']+=st.st_size
   if kind!='referenced' and datetime.datetime.now().timestamp()-st.st_mtime>86400:
    totals['not_referenced_older_than_24h']['files']+=1;totals['not_referenced_older_than_24h']['bytes']+=st.st_size
 emit('draft_reference_check',dict(totals))
else:emit('draft_reference_error',p.stderr[:1000])
command('old_release_config_references',['sh','-c',"grep -R -l -- '/opt/reestr/releases/20261114T120752Z-03a7b99ff73f' /etc/nginx /etc/systemd/system 2>/dev/null || true"])
