#!/usr/bin/env python3
"""Serial OSM acquisition and validated publication. Phones never call Overpass."""
from __future__ import annotations
import argparse
import collections
import copy
import datetime as dt
import json
import os
from pathlib import Path
import shutil
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from import_osm import MAX_BYTES, build_catalog, iso, read_json, timestamp

UTC = dt.timezone.utc
DEFAULT_ENDPOINT = 'https://overpass.private.coffee/api/interpreter'
MAX_SOURCE_BYTES = 64_000_000
VALIDITY = dt.timedelta(days=7)


class SnapshotExpired(ValueError):
    pass


def encoded(value):
    return (json.dumps(value, ensure_ascii=False, separators=(',', ':'), allow_nan=False) + '\n').encode()


def atomic_write(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    handle, name = tempfile.mkstemp(prefix='.' + path.name + '.', dir=path.parent)
    try:
        with os.fdopen(handle, 'wb') as stream:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(name, path)
    finally:
        if os.path.exists(name):
            os.unlink(name)


def registry_entries(path):
    entries = json.loads(path.read_text())['countries']
    codes = [item['code'] for item in entries]
    if len(codes) != len(set(codes)) or any(len(c) != 2 or not c.isupper() or not c.isalpha() for c in codes):
        raise ValueError('Invalid/duplicate country registry codes')
    return entries


def query_for(entry):
    selector = f'area["ISO3166-1"="{entry["code"]}"]["boundary"="administrative"]'
    if entry.get('adminLevel'):
        selector += f'["admin_level"="{entry["adminLevel"]}"]'
    return ('[out:json][timeout:35][maxsize:67108864];\n' + selector + '->.a;\n'
            '.a out tags;\nrel(area.a)["type"="enforcement"]["enforcement"="average_speed"]->.r;\n'
            '.r out meta geom;\nway(r.r:"section")->.w;\n.w out body;\nnode(w.w)(area.a);\nout ids;\n')


def validate_snapshot(raw, now, country, require_area=False):
    if raw.get('remark') or not isinstance(raw.get('elements'), list):
        raise ValueError('Partial/error Overpass response')
    snapshot = timestamp(raw['osm3s']['timestamp_osm_base'])
    if snapshot > now + dt.timedelta(minutes=5):
        raise ValueError('Future source snapshot')
    if snapshot + VALIDITY <= now:
        raise SnapshotExpired('Source snapshot is older than seven days')
    if require_area and not any(e.get('type') == 'area' and e.get('tags', {}).get('ISO3166-1') == country for e in raw['elements']):
        raise ValueError('Country boundary missing: zero results cannot establish absence of data')
    return snapshot


def endpoint_url(value):
    parsed = urllib.parse.urlsplit(value)
    if parsed.scheme != 'https' or not parsed.hostname or parsed.username or parsed.password:
        raise ValueError('Endpoint must be HTTPS without credentials')
    if parsed.hostname.endswith('overpass-api.de'):
        raise ValueError('Main Overpass service is excluded from this automated commercial-app pipeline; choose a permitting operator or your own service')
    return value


def download(entry, endpoint, contact_url, opener=urllib.request.urlopen):
    endpoint_url(endpoint)
    contact = urllib.parse.urlsplit(contact_url)
    if contact.scheme != 'https' or not contact.hostname or contact.username or contact.password:
        raise ValueError('A public HTTPS project/contact URL is required')
    request = urllib.request.Request(endpoint, data=urllib.parse.urlencode({'data': query_for(entry)}).encode(),
                                    headers={'User-Agent': f'ZwolnijCatalogUpdater/1.0 (+{contact_url})', 'Accept': 'application/json',
                                             'Content-Type': 'application/x-www-form-urlencoded'}, method='POST')
    with opener(request, timeout=50) as response:
        final = urllib.parse.urlsplit(response.geturl())
        if final.scheme != 'https' or final.hostname != urllib.parse.urlsplit(endpoint).hostname:
            raise ValueError('Unexpected source redirect')
        declared = response.headers.get('Content-Length')
        if declared is not None and int(declared) > MAX_SOURCE_BYTES:
            raise ValueError('Source response exceeds 64 MB')
        body = response.read(MAX_SOURCE_BYTES + 1)
        if len(body) > MAX_SOURCE_BYTES:
            raise ValueError('Source response exceeds 64 MB')
    validate_snapshot(json.loads(body), dt.datetime.now(UTC), entry['code'], require_area=True)
    return body


def input_path(folder, code):
    candidates = [folder / f'{code.lower()}-relations.json', folder / f'{code}.json']
    return next((p for p in candidates if p.exists()), candidates[0])


def counts(catalog):
    return collections.Counter(item['countryCode'] for item in catalog['sections'] if item['status'] == 'active')


def guard_coverage(previous, candidate, allow_change=False, intentionally_excluded=()):
    if not previous or allow_change:
        return
    before, after = counts(previous), counts(candidate)
    for code, old_count in before.items():
        if code in intentionally_excluded:
            continue
        if after[code] == 0 or after[code] < old_count * 0.8:
            raise ValueError(f'Coverage regression for {code}: {old_count} -> {after[code]}; publication stopped. --allow-coverage-change requires prior review.')


def retain_unavailable_countries(catalog, report, previous, coverage, now, previous_report=None):
    """Retain exact prior records on source failure, never renewing their expiry."""
    if not previous or not previous.get('expiresAt') or timestamp(previous['expiresAt']) <= now:
        return catalog
    if previous.get('schemaVersion') != 1 or previous.get('datasetID') != 'opp-europe-passenger':
        raise ValueError('Previous publication identity does not match this product')
    retained = []
    prior_coverage = {r['countryCode']: r for r in previous.get('countryCoverage', [])}
    for state in coverage:
        code = state['countryCode']
        # A fresh source reporting zero/dropped records goes through the drop
        # gate instead. Excluded countries must never return through a cache.
        if code in report['countries'] or state['status'] == 'excludedByPolicy':
            continue
        records = [r for r in previous['sections'] if r['countryCode'] == code]
        if not records or any(timestamp(r['checkedAt']) + VALIDITY <= now for r in records):
            continue
        retained.extend(copy.deepcopy(records))
        accepted = sum(r['status'] == 'active' for r in records)
        prior_stats = (previous_report or {}).get('countries', {}).get(code, {})
        metadata = prior_coverage.get(code, {})
        rejected = metadata.get('rejectedRelations', prior_stats.get('rejected', 0))
        state.update(status='available', acceptedSections=accepted,
                     sourceRelations=accepted + rejected, rejectedRelations=rejected,
                     snapshotAt=min((r['checkedAt'] for r in records), key=timestamp), updateStatus='retainedSnapshot',
                     detail='Retained exact previously published records because the source could not be renewed. Original source checks and expiry are unchanged. ' + state['detail'])
    if not retained:
        return catalog
    if catalog is None:
        catalog = copy.deepcopy(previous)
        catalog['sections'] = []
    catalog['sections'].extend(retained)
    identifiers = [r['section']['id'] for r in catalog['sections']]
    if len(identifiers) != len(set(identifiers)):
        raise ValueError('A source relation appears in both new and retained countries; publication requires review')
    catalog['sections'].sort(key=lambda r: (r['countryCode'], r['section']['id']))
    catalog['countries'] = sorted({r['countryCode'] for r in catalog['sections']})
    catalog['expiresAt'] = min(catalog['expiresAt'], previous['expiresAt'], key=timestamp)
    catalog['provenance']['retainedFromRevision'] = previous['revision']
    catalog['provenance']['retainedCountryCodes'] = sorted({r['countryCode'] for r in retained})
    return catalog


def finalize_catalog(catalog, coverage, previous, now):
    if timestamp(catalog['expiresAt']) <= now:
        raise ValueError('Candidate catalog has expired')
    catalog['publishedAt'] = iso(now)
    catalog['revision'] = max(int(now.timestamp()), (previous or {}).get('revision', 0) + 1)
    catalog['countryCoverage'] = coverage
    catalog['provenance']['generator'] = 'DataPipeline/update_catalog.py'
    body = encoded(catalog)
    if len(body) > MAX_BYTES:
        raise ValueError('Candidate catalog exceeds the app 20 MB limit')
    return body


def publish(output, catalog, report, license_path):
    body, report_body, license_body = encoded(catalog), encoded(report), license_path.read_bytes()
    if len(body) > MAX_BYTES:
        raise ValueError('Candidate catalog exceeds the app 20 MB limit')
    # catalog.json is the atomic commit point consumed by phones. GitHub commits
    # all resulting files together, so report/license and payload are one release.
    atomic_write(output / 'catalog.report.json', report_body)
    atomic_write(output / 'LICENSE', license_body)
    atomic_write(output / 'coverage.json', encoded({'publishedAt': catalog['publishedAt'], 'revision': catalog['revision'], 'countries': catalog['countryCoverage']}))
    atomic_write(output / 'catalog.json', body)


def run(args, fetcher=download, now=None, sleeper=time.sleep):
    fixed_now = now
    now = now or dt.datetime.now(UTC)
    entries = registry_entries(args.registry)
    requested = set(args.countries or [e['code'] for e in entries])
    unknown = requested - {e['code'] for e in entries}
    if unknown:
        raise ValueError(f'Unknown country codes: {sorted(unknown)}')
    previous_path = args.previous or args.output_dir / 'catalog.json'
    previous = json.loads(previous_path.read_text()) if previous_path.exists() else None
    current_path = args.output_dir / 'catalog.json'
    if current_path.exists() and current_path.resolve() != previous_path.resolve():
        current = json.loads(current_path.read_text())
        if previous is None or current['revision'] > previous['revision']:
            previous, previous_path = current, current_path
        elif current['revision'] == previous['revision'] and current != previous:
            raise ValueError('Two different payloads use the same publication revision')
    previous_report_path = previous_path.with_suffix('.report.json')
    previous_report = json.loads(previous_report_path.read_text()) if previous_report_path.exists() else None
    # Renew already published countries first, so a busy source cannot starve
    # the existing users behind a long alphabetic expansion queue.
    prior_countries = set(counts(previous)) if previous else set()
    entries.sort(key=lambda e: (e['code'] not in prior_countries, e['code']))
    args.input_dir.mkdir(parents=True, exist_ok=True)
    coverage, failures, usable = [], [], []
    network_halted = False
    halt_reason = ''
    consecutive_service_failures = 0
    for entry in entries:
        code = entry['code']
        state = {'countryCode': code, 'name': entry['name'], 'status': 'unavailable',
                 'sourceRelations': 0, 'acceptedSections': 0, 'rejectedRelations': 0,
                 'snapshotAt': None, 'lastAttemptAt': None, 'detail': '', 'updateStatus': 'notRequested'}
        if not entry['enabled']:
            state.update(status='excludedByPolicy', detail=entry['policyReason'], updateStatus='excludedByPolicy')
            coverage.append(state)
            continue
        path = input_path(args.input_dir, code)
        cached = None
        if path.exists():
            try:
                cached = read_json(path)
                snap = validate_snapshot(cached, now, code, require_area=True)
                state['snapshotAt'] = iso(snap)
            except (ValueError, KeyError, TypeError, OSError) as exc:
                state.update(status='stale' if isinstance(exc, SnapshotExpired) else 'unavailable', detail=str(exc))
                cached = None
        should_fetch = not args.offline and code in requested and (args.force or cached is None or timestamp(state['snapshotAt']) + dt.timedelta(hours=args.refresh_hours) <= now)
        if should_fetch and network_halted:
            state.update(updateStatus='deferredUsingCache' if cached else 'deferred', detail=halt_reason)
            should_fetch = False
        if should_fetch:
            state['lastAttemptAt'] = iso(dt.datetime.now(UTC))
            try:
                data = fetcher(entry, args.endpoint, args.contact_url)
                raw = json.loads(data)
                snap = validate_snapshot(raw, fixed_now or dt.datetime.now(UTC), code, require_area=True)
                atomic_write(path, data)
                cached = raw
                state.update(snapshotAt=iso(snap), updateStatus='downloaded', detail='')
                consecutive_service_failures = 0
                print(f'{code}: downloaded ({len(data)} bytes)', flush=True)
            except (urllib.error.URLError, TimeoutError, ValueError, KeyError, TypeError, OSError) as exc:
                message = f'{type(exc).__name__}: {exc}'
                failures.append({'countryCode': code, 'error': message})
                state.update(updateStatus='failedUsingCache' if cached else 'failed', detail=message)
                print(f'{code}: unavailable ({message})' + ('; retaining fresh cache' if cached else ''), flush=True)
                if isinstance(exc, urllib.error.HTTPError) and exc.code in {429, 403}:
                    network_halted = True
                    halt_reason = f'Source returned HTTP {exc.code}; remaining downloads deferred until a later run to respect server limits.'
                if isinstance(exc, (TimeoutError, urllib.error.URLError)):
                    consecutive_service_failures += 1
                    if consecutive_service_failures >= 3:
                        network_halted = True
                        halt_reason = 'Three consecutive source failures; remaining downloads deferred until a later run.'
                if isinstance(exc, urllib.error.HTTPError):
                    exc.close()
            if args.delay > 0:
                sleeper(args.delay)
        elif cached and not state['updateStatus'].startswith('deferred'):
            state['updateStatus'] = 'cachedFresh'
        if cached is not None:
            usable.append((code, path))
            state['sourceRelations'] = sum(e.get('type') == 'relation' for e in cached['elements'])
            if not state['sourceRelations']:
                state['status'] = 'noMappedSections'
        coverage.append(state)
    # Operational run report is separate from the published catalog. It persists
    # even when acquisition fails and never claims the old catalog was refreshed.
    attempt = {'attemptedAt': iso(now), 'mode': 'offline' if args.offline else 'download', 'published': False, 'countryCoverage': coverage, 'fetchFailures': failures}
    atomic_write(args.run_report, encoded(attempt))
    if usable:
        with tempfile.TemporaryDirectory(prefix='road-inputs-') as folder:
            stage = Path(folder)
            for code, source in usable:
                shutil.copyfile(source, stage / f'{code}.json')
            territory_codes = {e['code'] for e in entries if e.get('scope') == 'territory'}
            usable.sort(key=lambda item: (item[0] not in territory_codes, item[0]))
            catalog, report = build_catalog(stage, [code for code, _ in usable], allow_empty_report=True)
    else:
        catalog, report = None, {'countries': {}, 'inputFailures': [], 'acceptedTotal': 0}
    for state in coverage:
        statistics = report['countries'].get(state['countryCode'])
        if statistics:
            state.update(acceptedSections=statistics['accepted'], rejectedRelations=statistics['rejected'])
            state['status'] = 'available' if statistics['accepted'] else ('rejected' if statistics['relations'] else 'noMappedSections')
            if not state['detail']:
                state['detail'] = 'Partial OSM coverage; structurally checked, not officially verified.' if statistics['accepted'] else ('No source relations passed structural validation.' if statistics['relations'] else 'No mapped relations returned; this does not prove there are no real enforcement sections.')
    publication_now = fixed_now or dt.datetime.now(UTC)
    catalog = retain_unavailable_countries(catalog, report, previous, coverage, publication_now, previous_report)
    attempt['countryCoverage'] = coverage
    atomic_write(args.run_report, encoded(attempt))
    if catalog is None:
        raise ValueError('No sections passed validation; published catalog retained')
    guard_coverage(previous, catalog, args.allow_coverage_change, {e['code'] for e in entries if not e['enabled']})
    finalize_catalog(catalog, coverage, previous, publication_now)
    report.update(acceptedTotal=len(catalog['sections']), publicationRevision=catalog['revision'], publishedAt=catalog['publishedAt'], expiresAt=catalog['expiresAt'], countryCoverage=coverage, fetchFailures=failures)
    if report['inputFailures']:
        raise ValueError('Input validation failed; published catalog retained: ' + json.dumps(report['inputFailures']))
    publish(args.output_dir, catalog, report, args.license)
    attempt.update(published=True, revision=catalog['revision'], countryCoverage=coverage)
    atomic_write(args.run_report, encoded(attempt))
    result = {'revision': catalog['revision'], 'accepted': len(catalog['sections']), 'countries': dict(sorted(counts(catalog).items())),
              'statusCounts': dict(collections.Counter(item['status'] for item in coverage)), 'fetchFailures': len(failures), 'expiresAt': catalog['expiresAt']}
    print(json.dumps(result, ensure_ascii=False, indent=2), flush=True)
    if os.environ.get('GITHUB_ACTIONS') == 'true':
        if failures:
            print(f'::warning title=Source updates incomplete::{len(failures)} source requests failed. Retained records keep their original expiry; inspect countryCoverage.', flush=True)
        if timestamp(catalog['expiresAt']) - publication_now < dt.timedelta(days=2):
            print('::warning title=Catalog expires soon::Less than 48 hours remain. Restore source updates before the current catalog expires.', flush=True)
        summary_path = os.environ.get('GITHUB_STEP_SUMMARY')
        if summary_path:
            with open(summary_path, 'a', encoding='utf-8') as summary:
                summary.write(f"### Zwolnij catalog publication\n\nRevision: {catalog['revision']}. Sections: {len(catalog['sections'])}. Expires: {catalog['expiresAt']}.\n\n")
                summary.write('| Country | Data state | Included sections | Source update |\n|---|---|---:|---|\n')
                for item in coverage:
                    summary.write(f"| {item['countryCode']} | {item['status']} | {item['acceptedSections']} | {item['updateStatus']} |\n")
    return result


def parser():
    base = Path(__file__).resolve().parent
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--registry', type=Path, default=base / 'countries.json')
    p.add_argument('--input-dir', type=Path, default=base / 'inputs')
    p.add_argument('--output-dir', type=Path, default=base.parent / 'Data')
    p.add_argument('--previous', type=Path)
    p.add_argument('--license', type=Path, default=base.parent / 'Data' / 'LICENSE')
    p.add_argument('--run-report', type=Path, default=base.parent / 'Data' / 'latest-update-attempt.json')
    p.add_argument('--endpoint', default=os.environ.get('OPP_OVERPASS_URL', DEFAULT_ENDPOINT))
    p.add_argument('--contact-url', default=os.environ.get('OPP_CONTACT_URL', ''))
    p.add_argument('--countries', nargs='+')
    p.add_argument('--offline', action='store_true')
    p.add_argument('--force', action='store_true')
    p.add_argument('--refresh-hours', type=float, default=20)
    p.add_argument('--delay', type=float, default=15)
    p.add_argument('--allow-coverage-change', action='store_true')
    return p


def main():
    try:
        args = parser().parse_args()
        if (not args.offline and args.delay < 15) or args.refresh_hours < 1:
            raise ValueError('Invalid refresh interval or delay')
        if not args.offline:
            endpoint_url(args.endpoint)
            if not args.contact_url:
                raise ValueError('--contact-url (or OPP_CONTACT_URL) is required')
        run(args)
        return 0
    except (ValueError, OSError, KeyError, TypeError) as exc:
        print(str(exc), file=sys.stderr)
        return 1


if __name__ == '__main__':
    raise SystemExit(main())
