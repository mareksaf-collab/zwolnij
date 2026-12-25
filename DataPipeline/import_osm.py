#!/usr/bin/env python3
"""Build a conservative OPP catalog from saved, country-scoped Overpass JSON.

No routing service, nearest-node snapping, synthetic gates, or missing-road
interpolation is used. A record is accepted only when its explicit section ways
form a single connected chain containing the from/to nodes. OSM describes the
enforcement; structural checks do not establish its official operational status.
"""

from __future__ import annotations

import argparse
import calendar
import collections
import datetime as dt
import hashlib
import json
import math
from pathlib import Path
import re
import sys

UTC = dt.timezone.utc
LIFECYCLE = {"proposed", "planned", "construction", "disused", "abandoned", "demolished", "removed"}
ROAD_TYPES = {"motorway", "motorway_link", "trunk", "trunk_link", "primary", "primary_link",
              "secondary", "secondary_link", "tertiary", "tertiary_link", "unclassified",
              "residential", "living_street", "service", "road"}
MAX_BYTES = 20_000_000
MAX_SECTIONS = 10_000
MAX_VERTICES = 1_000_000


class Rejected(ValueError):
    def __init__(self, reason: str, detail: str = ""):
        super().__init__(detail or reason)
        self.reason = reason
        self.detail = detail or reason


def timestamp(value: str) -> dt.datetime:
    result = dt.datetime.fromisoformat(value.replace("Z", "+00:00"))
    if result.tzinfo is None:
        raise ValueError("Timestamp must contain a time zone")
    return result.astimezone(UTC)


def iso(value: dt.datetime) -> str:
    return value.astimezone(UTC).isoformat(timespec="seconds").replace("+00:00", "Z")


def speed_kmh(value: object) -> float:
    if not isinstance(value, str):
        raise Rejected("missing_maxspeed", "An explicit relation maxspeed is required")
    match = re.fullmatch(r"\s*([0-9]+(?:\.[0-9]+)?)\s*(km/h|mph)?\s*", value)
    if not match:
        raise Rejected("unsupported_maxspeed", f"Unsupported maxspeed: {value!r}")
    result = float(match[1]) * (1.609344 if match[2] == "mph" else 1.0)
    if not math.isfinite(result) or not 5 <= result <= 200:
        raise Rejected("unsupported_maxspeed", f"Out-of-range maxspeed: {value!r}")
    return round(result, 6)


def length_meters(value: str) -> float:
    match = re.fullmatch(r"\s*([0-9]+(?:\.[0-9]+)?)\s*(m|km)?\s*", value)
    if not match:
        raise Rejected("unsupported_length", f"Unsupported OSM length: {value!r}")
    return float(match[1]) * (1000 if match[2] == "km" else 1)


def check_tags(tags: dict, snapshot: dt.datetime, *, way: bool = False) -> None:
    for key, value in tags.items():
        if key.split(":", 1)[0] in LIFECYCLE and str(value).lower() not in {"no", "false", "0"}:
            raise Rejected("lifecycle_state", f"{key}={value}")
        if key in {"status", "state", "operational_status"} and str(value).lower() in LIFECYCLE | {"inactive", "no"}:
            raise Rejected("lifecycle_state", f"{key}={value}")
        if key.startswith("maxspeed") and ("conditional" in key or "lanes" in key):
            raise Rejected("conditional_or_lane_speed", f"{key}={value}")
    if "start_date" in tags:
        raw = tags["start_date"]
        parsed = None
        for pattern in ("%Y-%m-%d", "%d.%m.%Y", "%Y-%m", "%Y"):
            try:
                parsed = dt.datetime.strptime(raw, pattern).replace(tzinfo=UTC)
                # Partial dates do not prove an activation earlier in that
                # year/month. Use their latest possible date, conservatively.
                if pattern == "%Y":
                    parsed = parsed.replace(month=12, day=31)
                elif pattern == "%Y-%m":
                    parsed = parsed.replace(day=calendar.monthrange(parsed.year, parsed.month)[1])
                parsed = parsed.replace(hour=23, minute=59, second=59)
                break
            except ValueError:
                pass
        if parsed is None:
            raise Rejected("uncertain_start_date", f"start_date={raw}")
        if parsed > snapshot:
            raise Rejected("future_start_date", f"start_date={raw}")
    if "end_date" in tags:
        raise Rejected("end_date_present", f"end_date={tags['end_date']}")
    if way:
        if tags.get("highway") not in ROAD_TYPES:
            raise Rejected("unsupported_road_type", f"highway={tags.get('highway')}")
        for key in ("access", "vehicle", "motor_vehicle", "motorcar"):
            if tags.get(key) in {"no", "private"}:
                raise Rejected("restricted_passenger_access", f"{key}={tags[key]}")


def coordinate(value: dict) -> tuple[float, float]:
    try:
        lat, lon = float(value["lat"]), float(value["lon"])
    except (KeyError, TypeError, ValueError):
        raise Rejected("missing_geometry", "A section or gate coordinate is missing") from None
    if not (math.isfinite(lat) and math.isfinite(lon) and -85 <= lat <= 85 and -180 <= lon <= 180):
        raise Rejected("invalid_coordinate")
    return lat, lon


def distance(first: tuple[float, float], second: tuple[float, float]) -> float:
    lat1, lat2 = math.radians(first[0]), math.radians(second[0])
    dlat = lat2 - lat1
    dlon = math.radians(second[1] - first[1])
    h = math.sin(dlat / 2) ** 2 + math.cos(lat1) * math.cos(lat2) * math.sin(dlon / 2) ** 2
    return 12_742_000 * math.asin(math.sqrt(min(1, max(0, h))))


def build_record(relation: dict, ways: dict[int, dict], country: str,
                 snapshot: dt.datetime, inside_node_ids: set[int] | None = None) -> dict:
    tags = relation.get("tags", {})
    if tags.get("type") != "enforcement" or tags.get("enforcement") != "average_speed":
        raise Rejected("not_average_speed_relation")
    check_tags(tags, snapshot)
    limit = speed_kmh(tags.get("maxspeed"))
    # A directional relation must not carry a second unresolved speed profile.
    for key in ("maxspeed:forward", "maxspeed:backward", "maxspeed:motorcar"):
        if key in tags and speed_kmh(tags[key]) != limit:
            raise Rejected("conflicting_speed_profile", f"{key}={tags[key]}")

    members = relation.get("members", [])
    from_nodes = [m for m in members if m.get("role") == "from" and m.get("type") == "node"]
    to_nodes = [m for m in members if m.get("role") == "to" and m.get("type") == "node"]
    if len(from_nodes) != 1 or len(to_nodes) != 1:
        raise Rejected("gate_count", f"from={len(from_nodes)}, to={len(to_nodes)}")
    start, end = from_nodes[0], to_nodes[0]
    if start["ref"] == end["ref"]:
        raise Rejected("identical_gates")
    for member in members:
        role, kind = member.get("role", ""), member.get("type")
        if (role in {"from", "to", "device"} and kind == "node") or (role == "section" and kind == "way"):
            continue
        raise Rejected("unsupported_member", f"{kind} {member.get('ref')} role={role!r}")
    section_members = [m for m in members if m.get("role") == "section"]
    if not section_members:
        raise Rejected("no_section_ways")

    points: dict[int, tuple[float, float]] = {}
    neighbors: dict[int, set[int]] = collections.defaultdict(set)
    # Each edge also retains the source way orientation for oneway validation.
    edges: dict[tuple[int, int], tuple[int, int, dict]] = {}
    seen_ways: set[int] = set()
    used_ways = []
    for member in section_members:
        way_id = member["ref"]
        if way_id in seen_ways:
            raise Rejected("duplicate_way_member", str(way_id))
        seen_ways.add(way_id)
        source_way = ways.get(way_id)
        if source_way is None:
            raise Rejected("missing_way_metadata", str(way_id))
        way_tags = source_way.get("tags", {})
        check_tags(way_tags, snapshot, way=True)
        used_ways.append(source_way)
        nodes = source_way.get("nodes", [])
        geometry = member.get("geometry", [])
        if len(nodes) < 2 or len(nodes) != len(geometry):
            raise Rejected("way_geometry_mismatch", str(way_id))
        for node, value in zip(nodes, geometry):
            point = coordinate(value)
            if node in points and points[node] != point:
                raise Rejected("inconsistent_node_coordinate", str(node))
            points[node] = point
        for a, b in zip(nodes, nodes[1:]):
            if a == b or distance(points[a], points[b]) < 0.1:
                raise Rejected("degenerate_segment", str(way_id))
            edge = tuple(sorted((a, b)))
            if edge in edges:
                raise Rejected("duplicate_edge", str(way_id))
            edges[edge] = (a, b, way_tags)
            neighbors[a].add(b)
            neighbors[b].add(a)

    for gate in (start, end):
        if gate["ref"] not in points:
            raise Rejected("gate_not_in_section_graph", str(gate["ref"]))
        if coordinate(gate) != points[gate["ref"]]:
            raise Rejected("gate_coordinate_mismatch", str(gate["ref"]))
    if any(len(adjacent) > 2 for adjacent in neighbors.values()):
        raise Rejected("branched_section_graph")
    leaves = [node for node, adjacent in neighbors.items() if len(adjacent) == 1]
    if len(leaves) != 2:
        raise Rejected("not_single_open_chain", f"endpoints={len(leaves)}")
    chain, current, previous = [], leaves[0], None
    while True:
        chain.append(current)
        following = neighbors[current] - ({previous} if previous is not None else set())
        if not following:
            break
        if len(following) != 1:
            raise Rejected("ambiguous_chain")
        previous, current = current, next(iter(following))
        if len(chain) > len(points):
            raise Rejected("cyclic_section_graph")
    if len(chain) != len(points):
        raise Rejected("disconnected_section_graph")
    first, last = chain.index(start["ref"]), chain.index(end["ref"])
    path_nodes = chain[first:last + 1] if first < last else list(reversed(chain[last:first + 1]))
    if not 2 <= len(path_nodes) <= 10_000:
        raise Rejected("unsupported_path_size", str(len(path_nodes)))
    if inside_node_ids is not None and not set(path_nodes).issubset(inside_node_ids):
        raise Rejected("cross_border_or_unconfirmed_membership", "Every measured path node must be inside the queried country boundary")

    for a, b in zip(path_nodes, path_nodes[1:]):
        original_a, original_b, way_tags = edges[tuple(sorted((a, b)))]
        forward = (a, b) == (original_a, original_b)
        implicit_oneway = way_tags.get("junction") == "roundabout" or way_tags.get("highway") == "motorway"
        oneway = way_tags.get("oneway", "yes" if implicit_oneway else "no")
        if oneway not in {"yes", "1", "true", "-1", "no", "0", "false"}:
            raise Rejected("unsupported_oneway", str(oneway))
        if (oneway in {"yes", "1", "true"} and not forward) or (oneway == "-1" and forward):
            raise Rejected("wrong_oneway_direction")
        applicable_key = "maxspeed:forward" if forward else "maxspeed:backward"
        raw_way_limit = way_tags.get("maxspeed:motorcar", way_tags.get(applicable_key, way_tags.get("maxspeed")))
        if raw_way_limit is not None and speed_kmh(raw_way_limit) != limit:
            raise Rejected("way_speed_conflict", f"relation={limit}, way={raw_way_limit}")

    path = [points[node] for node in path_nodes]
    route_length = sum(distance(a, b) for a, b in zip(path, path[1:]))
    if not 50 <= route_length <= 100_000:
        raise Rejected("unsupported_route_length", str(round(route_length, 2)))
    if "length" in tags:
        # OSM length is a consistency hint, never a surveyed enforcement distance.
        reported_length = length_meters(tags["length"])
        if not 0.8 <= reported_length / route_length <= 1.2:
            raise Rejected("length_geometry_conflict", f"tag={reported_length}, geometry={route_length:.2f}")

    identifier = relation["id"]
    road_refs = sorted({w.get("tags", {}).get("ref") for w in used_ways if w.get("tags", {}).get("ref")})
    name = tags.get("name") or ("OPP " + tags["ref"] if tags.get("ref") else "OPP " + "/".join(road_refs[:3]) if road_refs else f"OPP OSM {identifier}")
    name = " ".join(name.split())[:200]
    return {
        "section": {"id": f"osm-relation-{identifier}", "name": name,
                    "speedLimitKmh": limit,
                    "path": [{"latitude": lat, "longitude": lon} for lat, lon in path]},
        "countryCode": country, "status": "active", "checkedAt": iso(snapshot),
        "vehicleClass": "passengerCar", "geometryKind": "roadPolyline",
        "provenance": {"relationURL": f"https://www.openstreetmap.org/relation/{identifier}",
                       "relationVersion": relation.get("version"),
                       "relationEditedAt": relation.get("timestamp"),
                       "snapshotAt": iso(snapshot),
                       "fromNodeID": start["ref"], "toNodeID": end["ref"],
                       "sectionWayIDs": [m["ref"] for m in section_members],
                       "osmTags": tags, "validation": "structural-only",
                       "trimmedWayTails": len(path_nodes) != len(chain)}
    }


def read_json(path: Path) -> dict:
    if path.stat().st_size > 64_000_000:
        raise ValueError(f"Input exceeds 64 MB: {path.name}")
    value = json.loads(path.read_text(encoding="utf-8"))
    if value.get("remark"):
        raise ValueError(f"Overpass returned a partial/error result: {value['remark']}")
    if not isinstance(value.get("elements"), list):
        raise ValueError(f"No Overpass elements: {path.name}")
    return value


def build_catalog(input_dir: Path, countries: list[str] | None = None, allow_empty_report: bool = False) -> tuple[dict | None, dict]:
    accepted, snapshots, sources = [], [], []
    report = {"validation": "structural-only; no official operational verification", "countries": {}, "inputFailures": []}
    matched = []
    for path in sorted(input_dir.glob("*.json")):
        match = re.fullmatch(r"([a-zA-Z]{2})(?:-relations)?\.json", path.name)
        if match and (not countries or match[1].upper() in countries):
            matched.append((match[1].upper(), path))
    if not matched:
        raise ValueError("No CC.json or cc-relations.json input files")
    if countries:
        order = {code: index for index, code in enumerate(countries)}
        matched.sort(key=lambda item: order[item[0]])
    seen_countries = set()
    seen_relations = set()
    for country, path in matched:
        if country in seen_countries:
            raise ValueError(f"Multiple relation files for {country}")
        seen_countries.add(country)
        try:
            raw = read_json(path)
            snapshot = timestamp(raw["osm3s"]["timestamp_osm_base"])
            elements = raw["elements"]
            supplements = []
            for supplement in (input_dir / f"{country.lower()}-ways.json", input_dir / f"{country}-ways.json"):
                if supplement.exists():
                    extra = read_json(supplement)
                    extra_snapshot = timestamp(extra["osm3s"]["timestamp_osm_base"])
                    if extra_snapshot != snapshot:
                        raise ValueError(f"Snapshot mismatch: {path.name} and {supplement.name}; fetch relations and ways in one query")
                    elements = elements + extra["elements"]
                    supplements.append({"file": supplement.name, "sha256": hashlib.sha256(supplement.read_bytes()).hexdigest()})
            ways = {e["id"]: e for e in elements if e.get("type") == "way"}
            has_boundary = any(e.get("type") == "area" and e.get("tags", {}).get("ISO3166-1") == country for e in elements)
            inside_node_ids = {e["id"] for e in elements if e.get("type") == "node"} if has_boundary else None
            relations = [e for e in raw["elements"] if e.get("type") == "relation"]
        except (ValueError, KeyError, TypeError, OSError) as exc:
            report["inputFailures"].append({"country": country, "file": path.name, "error": str(exc)})
            continue
        stats = {"relations": len(relations), "accepted": 0, "rejected": 0,
                 "snapshotAt": iso(snapshot), "rejectionReasons": {}, "rejections": []}
        reason_counts = collections.Counter()
        for relation in sorted(relations, key=lambda value: value["id"]):
            try:
                if relation["id"] in seen_relations:
                    raise Rejected("duplicate_cross_country_relation")
                record = build_record(relation, ways, country, snapshot, inside_node_ids)
                accepted.append(record)
                seen_relations.add(relation["id"])
                stats["accepted"] += 1
            except Rejected as exc:
                stats["rejected"] += 1
                reason_counts[exc.reason] += 1
                stats["rejections"].append({"relationID": relation.get("id"), "reason": exc.reason, "detail": exc.detail})
        stats["rejectionReasons"] = dict(sorted(reason_counts.items()))
        report["countries"][country] = stats
        if stats["accepted"]:
            snapshots.append(snapshot)
        sources.append({"country": country, "file": path.name, "sha256": hashlib.sha256(path.read_bytes()).hexdigest(), "snapshotAt": iso(snapshot), "supplements": supplements})
    if not accepted:
        if allow_empty_report:
            report["acceptedTotal"] = 0
            return None, report
        raise ValueError("No records passed structural validation; no catalog written. " + json.dumps(report, ensure_ascii=False))
    published = max(snapshots)
    accepted.sort(key=lambda item: (item["countryCode"], item["section"]["id"]))
    if len(accepted) > MAX_SECTIONS or sum(len(s["section"]["path"]) for s in accepted) > MAX_VERTICES:
        raise ValueError("Output exceeds catalog section/vertex limits")
    catalog = {
        "schemaVersion": 1, "datasetID": "opp-europe-passenger",
        "revision": int(published.timestamp()), "publishedAt": iso(published),
        # A newer country snapshot must not renew an older country's records.
        "expiresAt": iso(min(snapshots) + dt.timedelta(days=7)),
        "source": {"name": "OpenStreetMap contributors", "url": "https://www.openstreetmap.org",
                   "licenseName": "Open Database License (ODbL) 1.0",
                   "licenseURL": "https://opendatacommons.org/licenses/odbl/1-0/",
                   "attribution": "© OpenStreetMap contributors. Data available under the Open Database License (ODbL) 1.0."},
        "countries": sorted({s["countryCode"] for s in accepted}), "sections": accepted,
        "provenance": {"generator": "OPPPilot DataPipeline/import_osm.py", "inputs": sources,
                       "coverage": "Partial country coverage; only relations passing structural checks.",
                       "statusMeaning": "active means OSM describes average-speed enforcement without a rejected lifecycle state; not official verification."}
    }
    report["acceptedTotal"] = len(accepted)
    report["publishedAt"] = iso(published)
    report["expiresAt"] = catalog["expiresAt"]
    return catalog, report


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input-dir", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--report", type=Path)
    parser.add_argument("--countries", nargs="+", help="Optional ISO country codes, e.g. PL CZ NL")
    args = parser.parse_args()
    try:
        catalog, report = build_catalog(args.input_dir, [c.upper() for c in args.countries] if args.countries else None)
        encoded = (json.dumps(catalog, ensure_ascii=False, separators=(",", ":"), allow_nan=False) + "\n").encode("utf-8")
        if len(encoded) > MAX_BYTES:
            raise ValueError("Output exceeds the 20 MB app catalog limit")
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_bytes(encoded)
        report_path = args.report or args.output.with_suffix(".report.json")
        report_path.parent.mkdir(parents=True, exist_ok=True)
        report_path.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        print(json.dumps({"output": str(args.output), "bytes": len(encoded), "accepted": report["acceptedTotal"],
                          "countries": {country: {key: value for key, value in stats.items() if key != "rejections"} for country, stats in report["countries"].items()},
                          "inputFailures": report["inputFailures"]}, ensure_ascii=False, indent=2))
        return 0
    except (ValueError, OSError) as exc:
        print(str(exc), file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
