#!/usr/bin/env python3
"""Read-only resource and aggregate error diagnostics; no user images read."""
import subprocess,json,collections,re,os,datetime

def show(label,args):
 p=subprocess.run(args,capture_output=True,text=True);print(json.dumps({'section':label,'stdout':p.stdout,'error':p.stderr[:800],'code':p.returncode},ensure_ascii=False),flush=True)
show('resources',['sh','-c','df -h /; free -m; uptime; systemctl show reestr-backend -p ActiveState -p SubState -p NRestarts -p MemoryCurrent; docker stats --no-stream --format "{{.Name}}|{{.CPUPerc}}|{{.MemUsage}}"'])
show('recent_service_failures',['sh','-c',"journalctl -u reestr-backend --since '3 days ago' --no-pager | grep -Ei 'failed|killed|out of memory|no space' | tail -n 15 || true"])
sql='''SELECT json_build_object('action',action,'result',result,'explanation',left(explanation,200),'status',details->>'statusCode','reason',details->>'reasonCode','count',count(*),'last',max("createdAt")) FROM "TechnicalEvent" WHERE "createdAt">now()-interval '3 days' AND (action ILIKE '%photo%' OR action ILIKE '%inspection-drafts%' OR explanation ILIKE '%фото%' OR details->>'path' ILIKE '%photo%' OR details->>'route' ILIKE '%photo%') GROUP BY action,result,left(explanation,200),details->>'statusCode',details->>'reasonCode' ORDER BY count(*) DESC LIMIT 45'''
show('photo_event_summary',['runuser','-u','postgres','--','psql','-d','ersi_gbo','-At','-c',sql])
sql='''SELECT json_build_object('route',route,'code',code,'title',title,'status',status,'occurrences',occurrences,'last',"lastSeenAt") FROM "TechnicalProblem" WHERE "lastSeenAt">now()-interval '3 days' AND (route ILIKE '%photo%' OR route ILIKE '%inspection-drafts%' OR title ILIKE '%фото%' OR code ILIKE '%storage%') ORDER BY "lastSeenAt" DESC LIMIT 30'''
show('photo_problems',['runuser','-u','postgres','--','psql','-d','ersi_gbo','-At','-c',sql])
# Only aggregate request paths and status codes, never URLs, query strings or IPs.
counts=collections.Counter();since=(datetime.datetime.now()-datetime.timedelta(days=3)).strftime('%d/%b/%Y')
for path in ['/var/log/nginx/access.log','/var/log/nginx/access.log.1']:
 if not os.path.isfile(path):continue
 with open(path,errors='replace') as f:
  for line in f:
   m=re.search(r'"(?:POST|PUT|GET|PATCH) ([^ ?]+)(?:[^\"]*)" (\d{3}) ',line)
   if not m:continue
   route,status=m.groups()
   if '/photo' not in route and '/inspection-drafts' not in route:continue
   route=re.sub(r'/[a-f0-9]{8}-[a-f0-9-]{27,}', '/:id',route)
   counts[(route,status)]+=1
print(json.dumps({'section':'nginx_current_and_previous_log_photo_counts','counts':[{'route':r,'status':s,'count':n} for (r,s),n in counts.most_common(35)]}),flush=True)
sql='''SELECT json_build_object('action',action,'requests',count(*),'medianMs',percentile_cont(0.5) within group(order by (details->>'durationMs')::numeric),'p95Ms',percentile_cont(0.95) within group(order by (details->>'durationMs')::numeric),'maxMs',max((details->>'durationMs')::numeric)) FROM "TechnicalEvent" WHERE "createdAt">now()-interval '3 days' AND action IN ('POST /api/v1/inspections/photo-moderation/check','POST /api/v1/inspection-drafts/:id/files/:type') AND details->>'durationMs' ~ '^[0-9]+$' GROUP BY action'''
show('photo_server_timings',['runuser','-u','postgres','--','psql','-d','ersi_gbo','-At','-c',sql])
sql='''SELECT json_build_object('action',action,'status',details->>'statusCode','message',details->>'message','count',count(*)) FROM "TechnicalEvent" WHERE "createdAt">now()-interval '3 days' AND (action ILIKE '%photo%' OR action ILIKE '%inspection-drafts%') AND details->>'statusCode' IN ('400','401','403','409','413','422','500','502','503','504') GROUP BY action,details->>'statusCode',details->>'message' ORDER BY count(*) DESC LIMIT 30'''
show('photo_failure_messages',['runuser','-u','postgres','--','psql','-d','ersi_gbo','-At','-c',sql])
errors=collections.Counter()
for path in ['/var/log/nginx/error.log','/var/log/nginx/error.log.1']:
 if not os.path.isfile(path):continue
 with open(path,errors='replace') as f:
  for line in f:
   if '/photo' not in line and '/inspection-drafts' not in line:continue
   m=re.search(r'\*\d+ (.*?), client:',line)
   if m:errors[m.group(1)]+=1
print(json.dumps({'section':'nginx_photo_error_reasons','counts':errors},ensure_ascii=False),flush=True)
