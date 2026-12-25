import datetime as dt
import io
import json
from pathlib import Path
import tempfile
import unittest
import urllib.error
from contextlib import redirect_stdout
from import_osm import Rejected, build_record
from test_import_osm import fixture
from update_catalog import atomic_write, download, encoded, endpoint_url, finalize_catalog, guard_coverage, parser, query_for, run, validate_snapshot

NOW = dt.datetime(2026,12,25,14,tzinfo=dt.timezone.utc)


def source(code='PL', identifier=100, when='2026-12-25T12:00:00Z', empty=False):
    relation, ways, coords = fixture()
    relation['id'] = identifier
    elements = [{'type':'area','id':36000001,'tags':{'ISO3166-1':code}}]
    if not empty:
        elements += [relation] + [{'type':'way',**w} for w in ways.values()] + [{'type':'node','id':i} for i in range(1,5)]
    return {'osm3s':{'timestamp_osm_base':when},'elements':elements}


def entry(code='PL', enabled=True):
    return {'code':code,'name':code,'enabled':enabled,'adminLevel':'2','policyReason':None if enabled else 'Excluded by product policy'}


class UpdateTests(unittest.TestCase):
    def setup_files(self, folder, codes=('PL',)):
        root=Path(folder)
        (root/'registry.json').write_bytes(encoded({'countries':[entry(c) for c in codes]}))
        (root/'LICENSE').write_text('ODbL test notice')
        args=parser().parse_args(['--registry',str(root/'registry.json'),'--input-dir',str(root/'inputs'),'--output-dir',str(root/'output'),'--run-report',str(root/'attempt.json'),'--license',str(root/'LICENSE'),'--contact-url','https://example.test/project','--delay','0'])
        args.input_dir.mkdir()
        return args

    def test_partial_response_and_future_or_stale_snapshot_rejected(self):
        for raw in [dict(source(),remark='runtime error'),source(when='2026-12-26T12:00:00Z'),source(when='2026-12-01T12:00:00Z')]:
            with self.assertRaises(ValueError): validate_snapshot(raw,NOW,'PL',True)

    def test_missing_boundary_cannot_be_interpreted_as_empty_country(self):
        raw=source(empty=True);raw['elements']=[]
        with self.assertRaisesRegex(ValueError,'boundary'):validate_snapshot(raw,NOW,'PL',True)

    def test_country_crossing_rejected_even_when_relation_intersects_country(self):
        relation,ways,_=fixture()
        with self.assertRaises(Rejected) as caught:build_record(relation,ways,'PL',NOW,{1,2,3})
        self.assertEqual(caught.exception.reason,'cross_border_or_unconfirmed_membership')

    def test_complete_country_vertices_are_accepted(self):
        relation,ways,_=fixture()
        self.assertEqual(build_record(relation,ways,'PL',NOW,{1,2,3,4})['countryCode'],'PL')

    def test_rate_limit_stops_remaining_network_requests_and_preserves_catalog(self):
        with tempfile.TemporaryDirectory() as folder:
            args=self.setup_files(folder,('PL','CZ','AT'))
            args.output_dir.mkdir();old=b'previous publication';(args.output_dir/'catalog.json').write_bytes(old)
            # Use a valid previous envelope; the content must stay byte-for-byte unchanged.
            old=encoded({'revision':1,'sections':[]});(args.output_dir/'catalog.json').write_bytes(old)
            calls=[]
            def fetch(e,*_):
                calls.append(e['code']);raise urllib.error.HTTPError('https://example.test',429,'Too many requests',{},None)
            with redirect_stdout(io.StringIO()),self.assertRaises(ValueError):run(args,fetch,NOW)
            self.assertEqual(len(calls),1)
            self.assertEqual((args.output_dir/'catalog.json').read_bytes(),old)
            attempt=json.loads(args.run_report.read_text())
            self.assertFalse(attempt['published'])
            self.assertEqual(attempt['countryCoverage'][1]['updateStatus'],'deferred')

    def test_failed_download_keeps_fresh_cached_snapshot_and_expiry(self):
        with tempfile.TemporaryDirectory() as folder:
            args=self.setup_files(folder)
            old=encoded(source());path=args.input_dir/'pl-relations.json';path.write_bytes(old)
            args.force=True
            def fetch(*_):raise urllib.error.URLError('unavailable')
            with redirect_stdout(io.StringIO()):run(args,fetch,NOW)
            self.assertEqual(path.read_bytes(),old)
            catalog=json.loads((args.output_dir/'catalog.json').read_text())
            self.assertEqual(catalog['expiresAt'],'2027-01-01T12:00:00Z')
            self.assertEqual(catalog['countryCoverage'][0]['updateStatus'],'failedUsingCache')

    def test_freshness_skip_avoids_unnecessary_provider_calls(self):
        with tempfile.TemporaryDirectory() as folder:
            args=self.setup_files(folder);(args.input_dir/'pl-relations.json').write_bytes(encoded(source()))
            def fetch(*_):self.fail('fresh snapshot should be reused')
            with redirect_stdout(io.StringIO()):run(args,fetch,NOW)
            self.assertTrue(json.loads(args.run_report.read_text())['published'])

    def test_disabled_country_is_visible_but_never_fetched_or_published(self):
        with tempfile.TemporaryDirectory() as folder:
            args=self.setup_files(folder)
            args.registry.write_bytes(encoded({'countries':[entry(),entry('DE',False)]}))
            (args.input_dir/'pl-relations.json').write_bytes(encoded(source()))
            def fetch(*_):self.fail('disabled country must not be fetched')
            with redirect_stdout(io.StringIO()):run(args,fetch,NOW)
            catalog=json.loads((args.output_dir/'catalog.json').read_text())
            self.assertEqual(catalog['countries'],['PL'])
            self.assertEqual(next(x for x in catalog['countryCoverage'] if x['countryCode']=='DE')['status'],'excludedByPolicy')

    def test_successful_empty_country_does_not_claim_coverage(self):
        with tempfile.TemporaryDirectory() as folder:
            args=self.setup_files(folder,('PL','CZ'))
            (args.input_dir/'pl-relations.json').write_bytes(encoded(source()))
            (args.input_dir/'cz-relations.json').write_bytes(encoded(source('CZ',empty=True)))
            with redirect_stdout(io.StringIO()):run(args,lambda *_:self.fail('fresh'),NOW)
            catalog=json.loads((args.output_dir/'catalog.json').read_text())
            self.assertEqual(catalog['countries'],['PL'])
            self.assertEqual(next(x for x in catalog['countryCoverage'] if x['countryCode']=='CZ')['status'],'noMappedSections')

    def test_missing_country_does_not_disappear_from_report(self):
        with tempfile.TemporaryDirectory() as folder:
            args=self.setup_files(folder,('PL','AT'));args.offline=True
            (args.input_dir/'pl-relations.json').write_bytes(encoded(source()))
            with redirect_stdout(io.StringIO()):run(args,now=NOW)
            coverage=json.loads((args.output_dir/'coverage.json').read_text())['countries']
            self.assertEqual(next(x for x in coverage if x['countryCode']=='AT')['status'],'unavailable')

    def test_large_coverage_drop_requires_review(self):
        before={'sections':[{'countryCode':'PL','status':'active'}]*10}
        after={'sections':[{'countryCode':'PL','status':'active'}]*7}
        with self.assertRaises(ValueError):guard_coverage(before,after)
        guard_coverage(before,after,True)
        guard_coverage(before,after,False,{'PL'})

    def test_revision_increases_and_publication_never_renews_expiry(self):
        catalog={'expiresAt':'2027-01-01T12:00:00Z','provenance':{}}
        old={'revision':int(NOW.timestamp())+100}
        finalize_catalog(catalog,[],old,NOW)
        self.assertEqual(catalog['revision'],old['revision']+1)
        self.assertEqual(catalog['expiresAt'],'2027-01-01T12:00:00Z')

    def test_production_endpoint_rejects_main_service_and_insecure_urls(self):
        for value in ('http://example.test','https://user:pass@example.test','https://overpass-api.de/api/interpreter'):
            with self.assertRaises(ValueError):endpoint_url(value)
        self.assertEqual(endpoint_url('https://overpass.private.coffee/api/interpreter'),'https://overpass.private.coffee/api/interpreter')

    def test_query_contains_boundary_and_in_country_node_membership(self):
        query=query_for(entry('AT'))
        self.assertIn('.a out tags;',query)
        self.assertIn('node(w.w)(area.a);',query)
        self.assertIn('"ISO3166-1"="AT"',query)

    def test_atomic_write_replaces_complete_file(self):
        with tempfile.TemporaryDirectory() as folder:
            path=Path(folder)/'catalog.json';path.write_bytes(b'old')
            atomic_write(path,b'new complete content')
            self.assertEqual(path.read_bytes(),b'new complete content')
            self.assertEqual([p.name for p in path.parent.iterdir()],['catalog.json'])


class RecoveryTests(unittest.TestCase):
    setup_files = UpdateTests.setup_files
    def test_three_gateway_failures_defer_rest_and_leave_previous_publication(self):
        with tempfile.TemporaryDirectory() as folder:
            args=self.setup_files(folder,('AD','AL','AM','AT','AZ'))
            args.output_dir.mkdir();old=encoded({'revision':1,'sections':[]});(args.output_dir/'catalog.json').write_bytes(old)
            calls=[]
            def fetch(e,*_):
                calls.append(e['code']);raise urllib.error.HTTPError('https://example.test',504,'Gateway Timeout',{},None)
            with redirect_stdout(io.StringIO()),self.assertRaises(ValueError):run(args,fetch,NOW)
            self.assertEqual(len(calls),3)
            self.assertEqual((args.output_dir/'catalog.json').read_bytes(),old)
            state=json.loads(args.run_report.read_text())
            self.assertEqual(state['countryCoverage'][-1]['updateStatus'],'deferred')

    def test_existing_publication_countries_are_renewed_before_expansion(self):
        with tempfile.TemporaryDirectory() as folder:
            args=self.setup_files(folder,('AD','PL','CZ'))
            args.output_dir.mkdir();(args.output_dir/'catalog.json').write_bytes(encoded({'revision':1,'sections':[{'countryCode':'PL','status':'active'}]}))
            calls=[]
            def fetch(e,*_):
                calls.append(e['code']);raise urllib.error.HTTPError('https://example.test',429,'Too many requests',{},None)
            with redirect_stdout(io.StringIO()),self.assertRaises(ValueError):run(args,fetch,NOW)
            self.assertEqual(calls,['PL'])

    def test_only_empty_country_creates_report_but_no_false_publication(self):
        with tempfile.TemporaryDirectory() as folder:
            args=self.setup_files(folder,('AL',));args.offline=True
            (args.input_dir/'al-relations.json').write_bytes(encoded(source('AL',empty=True)))
            with redirect_stdout(io.StringIO()),self.assertRaises(ValueError):run(args,now=NOW)
            state=json.loads(args.run_report.read_text())
            self.assertFalse(state['published'])
            self.assertEqual(state['mode'],'offline')
            self.assertEqual(state['countryCoverage'][0]['status'],'noMappedSections')
            self.assertFalse((args.output_dir/'catalog.json').exists())



class RetainedPublicationTests(unittest.TestCase):
    def baseline(self):
        from import_osm import build_catalog
        with tempfile.TemporaryDirectory() as folder:
            path=Path(folder);(path/'PL.json').write_bytes(encoded(source()))
            value,_=build_catalog(path)
            return value

    def coverage(self, code='PL', status='unavailable'):
        return [{'countryCode':code,'status':status,'detail':'source unavailable','acceptedSections':0,'sourceRelations':0,'rejectedRelations':0}]

    def test_retains_exact_previous_records_without_mutating_previous_or_renewing_expiry(self):
        import copy
        from update_catalog import retain_unavailable_countries
        previous=self.baseline();original=copy.deepcopy(previous);coverage=self.coverage()
        result=retain_unavailable_countries(None,{'countries':{}},previous,coverage,NOW,{'countries':{'PL':{'rejected':2}}})
        self.assertEqual(previous,original)
        self.assertEqual(result['sections'],original['sections'])
        self.assertEqual(result['expiresAt'],original['expiresAt'])
        self.assertEqual(coverage[0]['updateStatus'],'retainedSnapshot')
        self.assertEqual(coverage[0]['sourceRelations'],3)
        result['sections'][0]['section']['name']='changed result'
        self.assertEqual(previous,original)

    def test_expired_previous_publication_is_never_retained(self):
        from update_catalog import retain_unavailable_countries
        previous=self.baseline();previous['expiresAt']='2026-12-25T13:59:59Z'
        self.assertIsNone(retain_unavailable_countries(None,{'countries':{}},previous,self.coverage(),NOW))

    def test_old_individual_record_is_never_renewed_by_newer_publication_expiry(self):
        from update_catalog import retain_unavailable_countries
        previous=self.baseline();previous['sections'][0]['checkedAt']='2026-12-01T00:00:00Z'
        self.assertIsNone(retain_unavailable_countries(None,{'countries':{}},previous,self.coverage(),NOW))

    def test_policy_exclusion_cannot_be_bypassed_by_previous_publication(self):
        from update_catalog import retain_unavailable_countries
        previous=self.baseline()
        self.assertIsNone(retain_unavailable_countries(None,{'countries':{}},previous,self.coverage(status='excludedByPolicy'),NOW))

    def test_fresh_zero_source_is_not_replaced_by_previous_records(self):
        from update_catalog import retain_unavailable_countries
        previous=self.baseline()
        self.assertIsNone(retain_unavailable_countries(None,{'countries':{'PL':{'accepted':0}}},previous,self.coverage(status='noMappedSections'),NOW))

    def test_new_country_plus_retained_country_uses_oldest_expiry(self):
        import copy
        from update_catalog import retain_unavailable_countries
        previous=self.baseline();candidate=copy.deepcopy(previous)
        candidate['sections'][0]['countryCode']='AD';candidate['sections'][0]['section']['id']='new-ad'
        candidate['countries']=['AD'];candidate['expiresAt']='2027-01-02T12:00:00Z'
        result=retain_unavailable_countries(candidate,{'countries':{'AD':{'accepted':1}}},previous,self.coverage(),NOW)
        self.assertEqual(len(result['sections']),2)
        self.assertEqual(result['expiresAt'],previous['expiresAt'])
        self.assertEqual(result['countries'],['AD','PL'])

    def test_duplicate_source_between_new_and_retained_country_blocks_publication(self):
        import copy
        from update_catalog import retain_unavailable_countries
        previous=self.baseline();candidate=copy.deepcopy(previous)
        candidate['sections'][0]['countryCode']='AD';candidate['countries']=['AD']
        with self.assertRaisesRegex(ValueError,'both new and retained'):
            retain_unavailable_countries(candidate,{'countries':{'AD':{'accepted':1}}},previous,self.coverage(),NOW)

    def test_current_output_revision_beats_explicit_older_baseline(self):
        with tempfile.TemporaryDirectory() as folder:
            args=UpdateTests().setup_files(folder)
            current=self.baseline();current['revision']=int(NOW.timestamp())+1000
            old=self.baseline();args.previous=Path(folder)/'older.json';args.previous.write_bytes(encoded(old))
            args.output_dir.mkdir();(args.output_dir/'catalog.json').write_bytes(encoded(current))
            (args.input_dir/'pl-relations.json').write_bytes(encoded(source()))
            args.offline=True
            with redirect_stdout(io.StringIO()):run(args,now=NOW)
            result=json.loads((args.output_dir/'catalog.json').read_text())
            self.assertEqual(result['revision'],current['revision']+1)

if __name__ == '__main__':
    unittest.main()
