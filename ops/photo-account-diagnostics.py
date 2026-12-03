#!/usr/bin/env python3
"""Read-only account-specific event metadata; no photos or biometrics read."""
import subprocess,json,re,os
uid=os.environ.get('DIAGNOSTIC_USER_ID','')
if not re.fullmatch(r'[a-f0-9]{8}-[a-f0-9-]{27}',uid):raise SystemExit('Invalid user ID')
def query(label,sql):
 p=subprocess.run(['runuser','-u','postgres','--','psql','-d','ersi_gbo','-At','-c',sql],capture_output=True,text=True)
 print(json.dumps({'section':label,'data':p.stdout,'error':p.stderr[:1000],'code':p.returncode},ensure_ascii=False),flush=True)
query('roles',f'''SELECT role FROM "UserRole" WHERE "userId"='{uid}' ''')
query('client_versions',f'''SELECT json_build_object('device',device,'version',"appVersion",'events',count(*),'last',max("createdAt")) FROM "TechnicalEvent" WHERE "actorId"='{uid}' AND "createdAt">now()-interval '4 days' GROUP BY device,"appVersion" ORDER BY count(*) DESC LIMIT 12''')
query('errors',f'''SELECT json_build_object('action',action,'result',result,'status',details->>'statusCode','message',details->>'message','explanation',explanation,'device',device,'version',"appVersion",'count',count(*),'first',min("createdAt"),'last',max("createdAt")) FROM "TechnicalEvent" WHERE "actorId"='{uid}' AND "createdAt">now()-interval '4 days' AND result NOT IN ('success','ok') GROUP BY action,result,details->>'statusCode',details->>'message',explanation,device,"appVersion" ORDER BY count(*) DESC LIMIT 35''')
query('photo_request_summary',f'''SELECT json_build_object('action',action,'status',details->>'statusCode','count',count(*),'first',min("createdAt"),'last',max("createdAt"),'medianMs',percentile_cont(0.5) WITHIN GROUP(ORDER BY (details->>'durationMs')::numeric)) FROM "TechnicalEvent" WHERE "actorId"='{uid}' AND "createdAt">now()-interval '4 days' AND (action ILIKE '%photo%' OR action ILIKE '%inspection-drafts%') AND details->>'durationMs' ~ '^[0-9]+$' GROUP BY action,details->>'statusCode' ORDER BY count(*) DESC LIMIT 25''')
query('rejections',f'''SELECT json_build_object('kind',d.kind,'explanation',d.explanation,'facts',d.facts,'at',d."lastSeenAt") FROM "InspectionDeviation" d JOIN "Inspection" i ON i.id=d."inspectionId" WHERE i."createdById"='{uid}' AND d."lastSeenAt">now()-interval '4 days' AND (d.kind ILIKE '%photo%' OR d.explanation ILIKE '%фото%') ORDER BY d."lastSeenAt" DESC LIMIT 20''')
query('draft_status',f'''SELECT json_build_object('id',id,'version',version,'number',fields->>'inspectionCertificateNumber','step',fields->>'screen','businessId',fields->>'draftInspectionId','fileCount',jsonb_object_length(files),'at',"updatedAt") FROM "InspectionDraft" WHERE "userId"='{uid}' ORDER BY "updatedAt" DESC LIMIT 10''')
