import datetime as dt
import json
import unittest
from unittest.mock import patch
import historical_observer as h

CANARY='USER_PRIVATE_FIXTURE_AND_QUERY_TOKEN'

class HistoricalTests(unittest.TestCase):
    def setUp(self):
        self.o=h.HistoricalObserver()
        self.o.current='nginx_file'

    def scan(self, t, method='GET', status=304, path='/api/v1/inspections'):
        self.o.scan(f'[{t}] "{method} {path}/{CANARY}?token={CANARY} HTTP/1.1" {status} 0','nginx')

    def rows(self):
        raw='\n'.join(json.dumps(x) for x in self.o.rows())
        self.assertNotIn(CANARY,raw)
        return h.h_validate(raw)

    def test_anchored_time_method_status_and_no_secret(self):
        self.scan('16/Dec/2026:09:39:59 +0500')
        self.scan('16/Dec/2026:09:40:00 +0500')
        self.scan('16/Dec/2026:10:21:42 +0500', 'PATCH', 503, '/api/v1/inspection-drafts')
        self.scan('16/Dec/2026:10:21:43 +0500', 'PATCH', 503, '/api/v1/inspection-drafts')
        self.scan('16/Dec/2026:11:04:59 +0500','GET',302)
        self.scan('16/Dec/2026:11:05:00 +0500')
        a=[(x['minute'],x['method'],x['route'],x['status'],x['count']) for x in self.rows() if x['type']=='http']
        self.assertEqual(a,[('2026-12-16T04:40:00Z','READ','inspections',304,1),('2026-12-16T05:21:00Z','WRITE','drafts',503,2),('2026-12-16T06:04:00Z','READ','inspections',302,1)])

    def test_disk_and_generic_error_separate_and_payments_excluded(self):
        self.o.current='postgres_journal'
        for msg in ['SQLSTATE 53100 '+CANARY,'ERROR other db issue '+CANARY,'ERROR SQLSTATE 53100 payment '+CANARY]:
            self.o.scan('2026-12-16T05:14:31Z '+msg,'postgres')
        self.o.current='backend_error_file'
        self.o.scan('2026-12-16T05:14:31Z ENOSPC '+CANARY,'backend')
        self.o.scan('2026-12-16T05:14:31Z PHOTO_SAVE_FAILED '+CANARY,'backend')
        a={(x['source'],x['signal']):x['count'] for x in self.rows() if x['type']=='error'}
        self.assertEqual(a,{('postgres_journal','PG_DISK_FULL_53100'):1,('postgres_journal','LOG_ERROR'):1,('backend_error_file','ENOSPC'):1,('backend_error_file','PHOTO_SAVE_FAILED'):1})

    def test_validator_rejects_injection_duplicate_partial_and_bad_minute(self):
        self.scan('16/Dec/2026:10:00:00 +0500')
        a=self.rows(); item=next(x for x in a if x['type']=='http')
        for edit in ({'route':CANARY},{'method':CANARY},{'source':CANARY},{'minute':'2026-12-16T04:39:00Z'},{'minute':'2026-12-16T06:05:00Z'},{'status':True},{'signal':CANARY},{'raw':CANARY}):
            with self.assertRaises(ValueError): h.h_validate('\n'.join(json.dumps(x) for x in [{**item,**edit},a[-1]]))
        for rows in ([item],[item,item,a[-1]],[a[-1],item]):
            with self.assertRaises(ValueError): h.h_validate('\n'.join(json.dumps(x) for x in rows))

    def test_fixed_sources_only_without_commands_or_service_checks(self):
        out=[]
        self.o.emit=out.extend
        with patch.object(self.o,'file') as f,patch.object(self.o,'journal') as j,patch.object(self.o,'command') as c:
            self.o.run()
        self.assertEqual(f.call_count,9)
        self.assertEqual(j.call_count,3)
        c.assert_not_called()
        self.assertEqual(out[-1]['signal'],'COLLECTION_COMPLETE')

if __name__=='__main__':
    unittest.main()
