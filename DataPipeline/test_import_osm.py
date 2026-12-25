import copy
import datetime as dt
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from import_osm import Rejected, build_catalog, build_record, speed_kmh


NOW = dt.datetime(2026, 12, 25, 12, tzinfo=dt.timezone.utc)


def fixture():
    coords = {i: {"lat": 52.0, "lon": 19.0 + (i - 1) * 0.001} for i in range(1, 6)}
    ways = {
        10: {"id": 10, "nodes": [1, 2, 3], "tags": {"highway": "primary", "maxspeed": "50"}},
        11: {"id": 11, "nodes": [4, 3], "tags": {"highway": "primary", "maxspeed": "50"}},
    }
    relation = {"type": "relation", "id": 100, "version": 2, "timestamp": "2026-12-01T10:00:00Z",
                "tags": {"type": "enforcement", "enforcement": "average_speed", "maxspeed": "50"},
                "members": [{"type": "node", "ref": 1, "role": "from", **coords[1]},
                            {"type": "way", "ref": 11, "role": "section", "geometry": [coords[i] for i in ways[11]["nodes"]]},
                            {"type": "way", "ref": 10, "role": "section", "geometry": [coords[i] for i in ways[10]["nodes"]]},
                            {"type": "node", "ref": 4, "role": "to", **coords[4]}]}
    return relation, ways, coords


class ImportTests(unittest.TestCase):
    def rejected(self, reason, relation, ways):
        with self.assertRaises(Rejected) as caught:
            build_record(relation, ways, "PL", NOW)
        self.assertEqual(caught.exception.reason, reason)

    def test_orders_explicit_chain_and_uses_gate_direction(self):
        relation, ways, coords = fixture()
        result = build_record(relation, ways, "PL", NOW)
        self.assertEqual([p["longitude"] for p in result["section"]["path"]], [coords[i]["lon"] for i in range(1, 5)])
        relation["members"][0]["role"] = "to"
        relation["members"][-1]["role"] = "from"
        backward = build_record(relation, ways, "PL", NOW)
        self.assertEqual(backward["section"]["path"], list(reversed(result["section"]["path"])))
        self.assertNotIn("measurementLengthMeters", result["section"])

    def test_trims_only_explicit_way_tail_at_gate_node(self):
        relation, ways, coords = fixture()
        relation["members"][0].update(ref=2, **coords[2])
        result = build_record(relation, ways, "PL", NOW)
        self.assertEqual(len(result["section"]["path"]), 3)
        self.assertTrue(result["provenance"]["trimmedWayTails"])

    def test_does_not_snap_gate_to_nearby_geometry(self):
        relation, ways, coords = fixture()
        relation["members"][0]["ref"] = 999
        self.rejected("gate_not_in_section_graph", relation, ways)

    def test_equal_coordinates_do_not_join_distinct_nodes(self):
        relation, ways, coords = fixture()
        ways[11]["nodes"] = [4, 333]
        self.rejected("not_single_open_chain", relation, ways)

    def test_branch_is_rejected(self):
        relation, ways, coords = fixture()
        ways[12] = {"id": 12, "nodes": [2, 5], "tags": {"highway": "primary"}}
        relation["members"].append({"type": "way", "ref": 12, "role": "section", "geometry": [coords[2], coords[5]]})
        self.rejected("branched_section_graph", relation, ways)

    def test_cycle_is_rejected(self):
        relation, ways, coords = fixture()
        ways[12] = {"id": 12, "nodes": [4, 1], "tags": {"highway": "primary"}}
        relation["members"].append({"type": "way", "ref": 12, "role": "section", "geometry": [coords[4], coords[1]]})
        self.rejected("not_single_open_chain", relation, ways)

    def test_missing_way_metadata_is_rejected(self):
        relation, ways, _ = fixture()
        del ways[10]
        self.rejected("missing_way_metadata", relation, ways)

    def test_mph_is_converted_without_rounding_to_another_limit(self):
        self.assertEqual(speed_kmh("50 mph"), 80.4672)
        self.assertEqual(speed_kmh("80 km/h"), 80)
        for value in ("50;80", "signals", "none", "GB:nsl_single", "50 @ (wet)", "50|80", None):
            with self.subTest(value=value), self.assertRaises(Rejected):
                speed_kmh(value)

    def test_conditionals_are_not_reduced_to_base_speed(self):
        relation, ways, _ = fixture()
        relation["tags"]["maxspeed:conditional"] = "30 @ (Mo-Fr 07:00-17:00)"
        self.rejected("conditional_or_lane_speed", relation, ways)
        del relation["tags"]["maxspeed:conditional"]
        ways[10]["tags"]["maxspeed:conditional"] = "30 @ (wet)"
        self.rejected("conditional_or_lane_speed", relation, ways)

    def test_partial_future_start_date_is_not_assumed_active(self):
        relation, ways, _ = fixture()
        for raw in ("2027", "2026", "2026-12", "2026-12-26", "26.12.2026"):
            with self.subTest(raw=raw):
                relation["tags"]["start_date"] = raw
                self.rejected("future_start_date", relation, ways)
        relation["tags"]["start_date"] = "2026-12-24"
        self.assertEqual(build_record(relation, ways, "PL", NOW)["status"], "active")

    def test_lifecycle_and_oneway_are_respected(self):
        relation, ways, _ = fixture()
        ways[10]["tags"]["construction"] = "primary"
        self.rejected("lifecycle_state", relation, ways)
        del ways[10]["tags"]["construction"]
        ways[11]["tags"]["oneway"] = "yes"
        self.rejected("wrong_oneway_direction", relation, ways)

    def test_motorway_has_implicit_oneway(self):
        relation, ways, _ = fixture()
        ways[11]["tags"]["highway"] = "motorway"
        self.rejected("wrong_oneway_direction", relation, ways)

    def test_way_limit_conflict_is_rejected(self):
        relation, ways, _ = fixture()
        ways[10]["tags"]["maxspeed"] = "70"
        self.rejected("way_speed_conflict", relation, ways)

    def test_length_conflict_is_rejected_without_scaling(self):
        relation, ways, _ = fixture()
        relation["tags"]["length"] = "1000"
        self.rejected("length_geometry_conflict", relation, ways)

    def test_unsupported_section_node_is_not_ignored(self):
        relation, ways, coords = fixture()
        relation["members"].append({"type": "node", "ref": 5, "role": "section", **coords[5]})
        self.rejected("unsupported_member", relation, ways)

    def test_disconnected_cycle_is_not_dropped(self):
        relation, ways, coords = fixture()
        extra = [{"lat": 53.0, "lon": 19.0}, {"lat": 53.001, "lon": 19.0},
                 {"lat": 53.001, "lon": 19.001}, {"lat": 53.0, "lon": 19.0}]
        ways[12] = {"id": 12, "nodes": [20, 21, 22, 20], "tags": {"highway": "primary"}}
        relation["members"].append({"type": "way", "ref": 12, "role": "section", "geometry": extra})
        self.rejected("disconnected_section_graph", relation, ways)

    def write_input(self, path, when, identifier=100):
        relation, ways, _ = fixture()
        relation["id"] = identifier
        data = {"osm3s": {"timestamp_osm_base": when}, "elements": [relation] +
                [{"type": "way", **way} for way in ways.values()]}
        path.write_text(json.dumps(data))

    def test_new_country_snapshot_does_not_extend_old_data_validity(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder)
            self.write_input(path / "PL.json", "2026-12-23T12:00:00Z")
            self.write_input(path / "CZ.json", "2026-12-25T12:00:00Z", 101)
            catalog, report = build_catalog(path)
            self.assertEqual(catalog["publishedAt"], "2026-12-25T12:00:00Z")
            self.assertEqual(catalog["expiresAt"], "2026-12-30T12:00:00Z")

    def test_way_supplement_from_another_snapshot_is_rejected(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder)
            self.write_input(path / "PL.json", "2026-12-25T12:00:00Z")
            self.write_input(path / "pl-ways.json", "2026-12-25T12:01:00Z")
            with self.assertRaisesRegex(ValueError, "Snapshot mismatch"):
                build_catalog(path)

    def test_no_accepted_records_does_not_overwrite_existing_catalog(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder)
            (path / "PL.json").write_text(json.dumps({"osm3s": {"timestamp_osm_base": "2026-12-25T12:00:00Z"}, "elements": []}))
            output = path / "catalog.json"
            output.write_text("existing known-good data")
            result = subprocess.run([sys.executable, str(Path(__file__).with_name("import_osm.py")),
                                     "--input-dir", str(path), "--output", str(output)], capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(output.read_text(), "existing known-good data")


if __name__ == "__main__":
    unittest.main()
