import subprocess,json,urllib.request
def cmd(label,args):
 p=subprocess.run(args,capture_output=True,text=True,timeout=45)
 print(json.dumps({'section':label,'code':p.returncode,'data':p.stdout[:20000],'error':p.stderr[:500]}),flush=True)
cmd('disk',['df','-h','/','/opt/reestr'])
cmd('memory',['free','-m'])
cmd('load',['uptime'])
cmd('services',['systemctl','show','reestr-backend','reestr-admin','nginx','postgresql','redis-server','-p','Id','-p','ActiveState','-p','SubState','-p','NRestarts','-p','MemoryCurrent'])
cmd('containers',['docker','ps','--format','{{.Names}} {{.Status}}'])
cmd('workers',['docker','stats','--no-stream','--format','{{.Name}} CPU={{.CPUPerc}} MEM={{.MemUsage}}'])
cmd('oom_count',['sh','-c',"journalctl -k --since '24 hours ago' --no-pager | grep -Eic 'out of memory|oom-kill|killed process' || true"])
def q(label,sql):cmd(label,['runuser','-u','postgres','--','psql','-d','ersi_gbo','-At','-c',sql])
q('database',"SELECT json_build_object('size',pg_size_pretty(pg_database_size(current_database())),'connections',(SELECT count(*) FROM pg_stat_activity),'blocked',(SELECT count(*) FROM pg_stat_activity WHERE wait_event_type='Lock'),'longTransactions',(SELECT count(*) FROM pg_stat_activity WHERE xact_start<now()-interval '1 minute' AND state<>'idle'))")
q('http_24h',"""SELECT json_build_object('action',action,'status',details->>'statusCode','version',\"appVersion\",'count',count(*),'medianMs',percentile_cont(.5) WITHIN GROUP(ORDER BY (details->>'durationMs')::numeric),'p95Ms',percentile_cont(.95) WITHIN GROUP(ORDER BY (details->>'durationMs')::numeric),'last',max(\"createdAt\")) FROM \"TechnicalEvent\" WHERE \"createdAt\">now()-interval '24 hours' AND details->>'durationMs' ~ '^[0-9]+$' AND (action ILIKE '%draft%' OR details->>'statusCode' ~ '^5') GROUP BY action,details->>'statusCode',\"appVersion\" ORDER BY max(\"createdAt\") DESC LIMIT 60""")
q('active_duplicates',"""SELECT count(*) FROM (SELECT \"organizationId\",\"certificateNumber\" FROM \"Inspection\" WHERE \"certificateNumber\" IS NOT NULL AND status NOT IN ('blocked','rejected') GROUP BY \"organizationId\",\"certificateNumber\" HAVING count(*)>1) a""")
q('draft_summary',"""SELECT json_build_object('count',count(*),'latest',max(\"updatedAt\"),'withFiles',count(*) FILTER(WHERE files<>'{}'::jsonb),'invalidIdentity',count(*) FILTER(WHERE fields->>'localDraftId' IS DISTINCT FROM id OR fields->>'organizationId' IS DISTINCT FROM \"organizationId\")) FROM \"InspectionDraft\"""")
q('submitted_summary',"""SELECT json_build_object('status',status,'count',count(*),'withoutPhotos',count(*) FILTER(WHERE NOT EXISTS(SELECT 1 FROM \"InspectionPhoto\" p WHERE p.\"inspectionId\"=i.id))) FROM \"Inspection\" i WHERE i.\"createdAt\">now()-interval '24 hours' GROUP BY status""")
q('schema',"SELECT migration_name,finished_at IS NOT NULL,rolled_back_at IS NOT NULL FROM _prisma_migrations ORDER BY started_at DESC LIMIT 3")
for name,url in [('backend','http://127.0.0.1:3000/api/v1/health')]:
 try:
  with urllib.request.urlopen(url,timeout=5) as r:print(json.dumps({'section':name,'status':r.status,'data':r.read(5000).decode()}),flush=True)
 except Exception as e:print(json.dumps({'section':name,'error':str(e)}),flush=True)

q('recent_errors',"""SELECT json_build_object('action',action,'status',details->>'statusCode','message',details->>'message','count',count(*),'last',max(\"createdAt\")) FROM \"TechnicalEvent\" WHERE \"createdAt\">now()-interval '2 hours' AND details->>'statusCode' ~ '^[45]' GROUP BY action,details->>'statusCode',details->>'message' ORDER BY max(\"createdAt\") DESC LIMIT 20""")

cmd('capacity_breakdown',['du','-sh','/opt/reestr/backups','/opt/reestr/storage','/opt/reestr/releases','/opt/reestr/app','/var/lib/docker'])
cmd('backup_inventory',['sh','-c',"find /opt/reestr/backups -mindepth 1 -maxdepth 1 -type d | wc -l"])
