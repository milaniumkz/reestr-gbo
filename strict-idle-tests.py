import datetime as dt
import importlib.util
import tempfile
import unittest
from pathlib import Path
SRC=Path(__file__).with_name('strict-idle-gate.py')
SPEC=importlib.util.spec_from_file_location('gate', SRC)
GATE=importlib.util.module_from_spec(SPEC); SPEC.loader.exec_module(GATE)
NOW=dt.datetime(2026,12,23,9,50,tzinfo=dt.timezone.utc)

def line(seconds,method='GET',route='/health',offset=0):
    stamp=(NOW+dt.timedelta(seconds=seconds)).astimezone(dt.timezone(dt.timedelta(hours=offset)))
    return f'FIXTURE_PRIVATE [{stamp:%d/%b/%Y:%H:%M:%S %z}] "{method} {route} HTTP/1.1" 200 0\n'

class GateTests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory()
        self.current=Path(self.tmp.name)/'access.log'
        self.rotated=Path(self.tmp.name)/'access.log.1'
    def tearDown(self):self.tmp.cleanup()
    def check(self):return GATE.observe((self.current,self.rotated), NOW)
    def test_quiet(self):
        self.current.write_text(line(-600,'PUT','/api/v1/inspection-drafts/old')+line(-5,'GET','/api/v1/inspection-drafts/current'))
        self.assertEqual(self.check(),('QUIET_WINDOW',0))
    def test_heartbeat_and_save_are_active_even_without_submission(self):
        self.current.write_text(line(-600)+line(-3,'POST','/api/v1/inspection-drafts/fake/heartbeat',5)+line(-1,'PUT','/api/v1/inspection-drafts/fake?private=secret'))
        self.assertEqual(self.check(),('ACTIVE_INSPECTIONS',2))
    def test_photo_and_quality_mutations(self):
        self.current.write_text(line(-600)+line(-8,'POST','/api/v1/inspections/fake/photos')+line(-7,'PATCH','/api/v1/inspections/fake/status'))
        self.assertEqual(self.check(),('ACTIVE_INSPECTIONS',2))
    def test_recent_rotation_requires_previous_coverage(self):
        self.current.write_text(line(-5))
        self.assertEqual(self.check(),('COVERAGE_UNVERIFIED',0))
        self.rotated.write_text(line(-600)+line(-20))
        self.assertEqual(self.check(),('QUIET_WINDOW',0))
        self.rotated.write_text(line(-600)+line(-20,'POST','/api/v1/inspection-drafts/fake/claim'))
        self.assertEqual(self.check(),('ACTIVE_INSPECTIONS',1))
    def test_unreadable_or_unparseable_is_closed(self):
        self.assertEqual(self.check(),('COVERAGE_UNVERIFIED',0))
        self.current.write_text('unverified format\n')
        self.assertEqual(self.check(),('COVERAGE_UNVERIFIED',0))
        self.current.write_text(line(121))
        self.assertEqual(self.check(),('COVERAGE_UNVERIFIED',0))
    def test_partial_tail_closed(self):
        self.current.write_text(line(-600)+line(-1).rstrip('\n'))
        self.assertEqual(self.check(),('COVERAGE_UNVERIFIED',0))
    def test_last_5_min_boundary_and_other_routes(self):
        self.current.write_text(line(-600)+line(-300,'PUT','/api/v1/inspection-drafts/fake')+line(-1,'POST','/api/v1/unrelated'))
        self.assertEqual(self.check(),('ACTIVE_INSPECTIONS',1))
    def test_stale_log_without_recent_record_is_closed(self):
        self.current.write_text(line(-600)+line(-120))
        self.assertEqual(self.check(),('COVERAGE_UNVERIFIED',0))
    def test_reject_symlink(self):
        target=Path(self.tmp.name)/'target'; target.write_text(line(-600))
        self.current.symlink_to(target)
        self.assertEqual(self.check(),('COVERAGE_UNVERIFIED',0))
if __name__=='__main__':unittest.main()
