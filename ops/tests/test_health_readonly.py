import datetime as dt
import importlib.util
import io
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

MODULE=Path(__file__).resolve().parents[1]/'health-readonly.py'
spec=importlib.util.spec_from_file_location('health_readonly',MODULE)
h=importlib.util.module_from_spec(spec);spec.loader.exec_module(h)
NOW=dt.datetime(2026,12,16,5,0,tzinfo=dt.timezone.utc)
CANARY='SECRET_TOKEN_CANARY_+70000000000_document_SYNTHETIC_00000000-0000-4000-8000-000000000000'

class HealthTests(unittest.TestCase):
    def observer(self):
        output=[];return h.Observer(NOW,output.append),output

    def report(self,observer,output):
        for (code,component,stamp),count in observer.counts.items():output.append(h.row(code,component,count,stamp))
        output.append(h.row('COLLECTION_COMPLETE','collector',1,NOW))
        text='\n'.join(json.dumps(x) for x in output)
        self.assertNotIn(CANARY,text)
        h.validate_report(text)
        return output

    def test_24_hour_window_and_future_exclusion(self):
        o,out=self.observer()
        for stamp in ('2026-12-15T04:59:59Z','2026-12-15T05:00:00Z','2026-12-16T04:59:59Z','2026-12-16T05:00:01Z'):
            o.scan(stamp+' DRAFT_IN_USE '+CANARY,'backend')
        result=self.report(o,out)
        self.assertEqual(sum(x['count'] for x in result if x['code']=='DRAFT_IN_USE'),2)

    def test_nginx_draft_conflict_no_query_or_identity_export(self):
        o,out=self.observer()
        line='192.0.2.1 - - [16/Dec/2026:09:00:00 +0500] "POST /api/v1/inspection-drafts/'+CANARY+'/claim?token='+CANARY+' HTTP/1.1" 409 123'
        o.scan(line,'nginx');result=self.report(o,out)
        self.assertTrue(any(x['code']=='HTTP_409' and x['component']=='drafts' for x in result))

    def test_role_routing_and_photos_and_inspections(self):
        for route,component in [('/api/v1/inspections/id/submit','role_routing'),('/api/v1/inspections/id/approve','role_routing'),('/api/v1/inspections/id/status','role_routing'),('/api/v1/inspections/id/quality-review/claim','role_routing'),('/api/v1/inspections/id/review-data','role_routing'),('/api/v1/inspection-drafts/id/files/primary_tech','photos'),('/api/v1/inspections/id/photos','photos'),('/api/v1/inspections','inspections')]:
            with self.subTest(component=component):
                event=h.classify('"POST '+route+' HTTP/1.1" 503 0','nginx')
                self.assertEqual(event,('HTTP_503',component))

    def test_http_cache_and_redirect_are_distinct(self):
        o,out=self.observer()
        for status in (101,200,300,301,302,303,304,305,307,308):
            o.scan(f'[16/Dec/2026:04:00:00 +0000] "GET /api/v1/inspections/{CANARY}?token={CANARY} HTTP/1.1" {status} 0','nginx')
        result=self.report(o,out)
        codes={x['code']:x['count'] for x in result if x['component']=='inspections'}
        self.assertEqual(codes,{'HTTP_SUCCESS':1,'HTTP_REDIRECT':5,'HTTP_NOT_MODIFIED':1,'HTTP_OTHER_3XX':2})

    def test_payment_events_excluded(self):
        o,out=self.observer()
        for text in ['2026-12-16T04:00:00Z payment ERROR DRAFT_IN_USE '+CANARY,'2026-12-16T04:00:00Z invoice No space left on device','[16/Dec/2026:04:00:00 +0000] "POST /api/v1/inspections/id/payments HTTP/1.1" 500 0']:
            o.scan(text,'backend')
        result=self.report(o,out)
        self.assertFalse(any(x['code'] in ('DRAFT_IN_USE','LOG_ERROR','ENOSPC','HTTP_500') for x in result))

    def test_journal_timestamp_not_body_timestamp(self):
        actual=int(dt.datetime(2026,12,16,4,tzinfo=dt.timezone.utc).timestamp()*1e6)
        line=json.dumps({'__REALTIME_TIMESTAMP':str(actual),'MESSAGE':'2020-01-01T00:00:00Z ENOSPC '+CANARY,'_PID':'99999','USER':CANARY})
        o,out=self.observer();o.scan(line,'backend');result=self.report(o,out)
        self.assertTrue(any(x['code']=='ENOSPC' and x['time']=='2026-12-16T04:00:00Z' for x in result))

    def test_untimed_errors_are_not_silently_counted_as_today(self):
        o,out=self.observer();o.scan('ERROR DRAFT_IN_USE '+CANARY,'backend');result=self.report(o,out)
        self.assertTrue(any(x['code']=='SOURCE_UNTIMED_RECORDS' for x in result))
        self.assertFalse(any(x['code']=='DRAFT_IN_USE' for x in result))

    def test_unknown_components_and_codes_rejected(self):
        for key in ('code','component'):
            item=h.row('LOG_ERROR','backend',1,NOW);item[key]=CANARY
            with self.assertRaisesRegex(ValueError,'Invalid report'):h.validate_report(json.dumps(item))

    def test_arbitrary_fields_and_bad_counts_rejected(self):
        good=h.row('COLLECTION_COMPLETE','collector',1,NOW)
        for change in ({'message':CANARY},{'count':CANARY},{'count':True},{'count':-1},{'count':2**63},{'time':CANARY}):
            item={**good,**change}
            with self.assertRaises(ValueError):h.validate_report(json.dumps(item))

    def test_partial_report_rejected(self):
        with self.assertRaises(ValueError):h.validate_report(json.dumps(h.row('BYTES_AVAILABLE','disk',0,NOW)))

    def test_corrupt_json_never_echoes_input(self):
        with self.assertRaisesRegex(ValueError,'^Invalid report$'):h.validate_report(CANARY)

    def test_hourly_aggregation(self):
        o,out=self.observer()
        for _ in range(100):o.scan('2026-12-16T04:01:20Z DRAFT_LEASE_REQUIRED '+CANARY,'backend')
        result=self.report(o,out)
        events=[x for x in result if x['code']=='DRAFT_LEASE_REQUIRED']
        self.assertEqual(len(events),1);self.assertEqual(events[0]['count'],100)

    def test_file_budget_and_symlinks(self):
        with tempfile.TemporaryDirectory() as folder:
            target=Path(folder)/'test.log';target.write_text(('2026-12-16T04:00:00Z DRAFT_IN_USE '+CANARY+'\n')*100)
            link=Path(folder)/'link.log';link.symlink_to(target)
            o,out=self.observer();o.file('backend',str(link))
            self.assertTrue(any(x['code']=='SOURCE_READ_FAILED' for x in out))
            with patch.object(h,'MAX_FILE',512):o.file('backend',str(target))
            self.assertTrue(any(x['code']=='SOURCE_LIMIT' for x in out));self.report(o,out)

    def test_missing_and_corrupt_gzip_are_coverage_failures(self):
        with tempfile.TemporaryDirectory() as folder:
            o,out=self.observer();o.file('backend',folder+'/missing')
            target=Path(folder)/'bad.gz';target.write_bytes(b'not gzip '+CANARY.encode())
            o.file('backend',str(target));self.report(o,out)
            self.assertTrue(any(x['code']=='SOURCE_MISSING' for x in out))
            self.assertTrue(any(x['code']=='SOURCE_READ_FAILED' for x in out))

    def test_command_errors_suppress_stderr(self):
        o,out=self.observer()
        with patch.object(h.subprocess,'run',side_effect=OSError(CANARY)):
            self.assertIsNone(o.command(['systemctl','show','reestr-backend'],'backend'))
        self.report(o,out)

    def test_timezone_boundary(self):
        self.assertEqual(h.event_time('[15/Dec/2026:10:00:00 +0500]'),NOW-dt.timedelta(hours=24))

    def test_generic_error_does_not_export_message(self):
        o,out=self.observer();o.scan('2026-12-16T04:00:00Z ERROR '+CANARY,'backend')
        result=self.report(o,out);self.assertTrue(any(r['code']=='LOG_ERROR' for r in result))

    def test_oversized_line_never_becomes_an_event(self):
        with tempfile.TemporaryDirectory() as folder:
            target=Path(folder)/'large.log';target.write_text('2026-12-16T04:00:00Z DRAFT_IN_USE '+CANARY*1000+'\n')
            o,out=self.observer();o.file('backend',str(target));result=self.report(o,out)
            self.assertTrue(any(r['code']=='SOURCE_LIMIT' for r in result))
            self.assertFalse(any(r['code']=='DRAFT_IN_USE' for r in result))

    def test_workflow_has_no_remote_staging_or_hostkey_bypass(self):
        workflow=(MODULE.parents[1]/'.github/workflows/health-readonly.yml').read_text()
        self.assertIn('StrictHostKeyChecking=yes',workflow)
        self.assertIn("'python3 -I -B -u -' < ops/health-readonly.py",workflow)
        for forbidden in ('scp ', 'rsync ', 'ssh-keyscan', 'StrictHostKeyChecking=no', 'secrets: inherit'):
            self.assertNotIn(forbidden,workflow)

    def test_fixed_paths_no_db_or_env_or_media_reads(self):
        paths=[p for _,p in h.VOLUME_PATHS]+[p for _,p in h.LOGS]
        self.assertFalse(any('.env' in p or 'postgres.dump' in p for p in paths))
        source=MODULE.read_text()
        self.assertNotIn('DATABASE_URL',source)
        self.assertNotIn('shutil',source)
        self.assertNotIn('shell=True',source)
        self.assertNotIn('os.remove',source)

if __name__=='__main__':unittest.main()
