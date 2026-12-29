"""Small geometry and contract tests. No network or local route required."""

import unittest
from collections import Counter
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

import numpy as np
import towns as t
from common import ROAD
from scipy.spatial import cKDTree
from shapely import LineString, Polygon, STRtree, orient_polygons


class TownTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        Path(".work").mkdir(exist_ok=True)

    def test_reconcile_approach_without_changing_shared_edge(self):
        with TemporaryDirectory(dir=".work") as tmp:
            folder = Path(tmp)
            (folder / "n").mkdir()
            base = folder / "n/0_0"
            street = {"grade": 1, "c": 2, "w": 7, "walk": [2, 2], "p": [400, 0, 400, 1024]}
            t.dump(base.with_suffix(".st"), {"streets": [street]})
            base.with_suffix(".bl").write_bytes(b"BL01\x00\x00")
            h = np.full((513, 513), 2800, "<u2")
            h[0] = 2600
            h.tofile(base.with_suffix(".h"))
            with patch.multiple(t, create=True, output=folder, road_tree=cKDTree([[600, 300]])):
                t.finish_approaches("0_0")
            result = np.fromfile(base.with_suffix(".h"), "<u2").reshape(513, 513)
            np.testing.assert_array_equal(result[0], h[0])
            self.assertLess(np.abs(np.diff(result[:, 200].astype(float))).max() * 0.025, 1)

    def test_section_width_lanes_and_edges(self):
        row = t.street(
            {
                "highway": "tertiary",
                "name": "Judah Street",
                "oneway": "yes",
                "lanes": "2",
                "width": "24 ft",
                "sidewalk": "right",
                "sidewalk:right:width": "2.5",
                "parking:right": "lane",
            },
            True,
        )
        self.assertEqual(row["w"], 7.3)
        self.assertEqual(row["l"], [2, 0])
        self.assertEqual(row["walk"], [0, 2.5])
        self.assertEqual(row["park"], [0, 1])
        self.assertEqual(row["tram"], 1)
        self.assertEqual(t.street({"highway": "service", "bridge": "yes"}, False)["grade"], 0)

    def test_roof_rejects_nodata_and_uses_interior(self):
        p = Polygon([(0, 0), (0, 12), (12, 12), (12, 0)])
        a = np.full((640, 640), np.nan)
        self.assertEqual(t.roof(p, np.zeros(2), a), (0, 0))
        a[64:70, 64:70] = 8
        a[63, :] = 70
        a[65, 65] = 60
        self.assertEqual(t.roof(p, np.zeros(2), a), (8, 0))
        a[64:70, 66:68] = 10
        height, rise = t.roof(p, np.zeros(2), a)
        self.assertEqual(height, 8)
        self.assertGreater(rise, 0)

    def test_front_ignores_driveway_and_detects_corner(self):
        p = orient_polygons(Polygon([(0, 0), (0, 16), (10, 16), (10, 0)]), exterior_cw=True)
        lines = [
            (LineString([(-5, -6), (30, -6)]), {"c": 2, "w": 7}),
            (LineString([(20, -10), (20, 30)]), {"c": 2, "w": 7}),
            (LineString([(2, 17), (3, 20)]), {"c": 1, "w": 3}),
        ]
        result = t.facade(p, lines, STRtree([v[0] for v in lines]))
        front, normal, corner, drive = result
        self.assertEqual(p.exterior.coords[front][1], 0)
        self.assertAlmostEqual(normal[1], -1)
        self.assertTrue(corner and drive)

    def test_seams_with_negative_indices_and_four_owners(self):
        with TemporaryDirectory(dir=".work") as tmp:
            folder = Path(tmp)
            (folder / "n").mkdir()
            keys = ["9_-10", "10_-10", "9_-9", "10_-9"]
            for i, key in enumerate(keys):
                np.full((513, 513), i + 3, "<u2").tofile(folder / "n" / f"{key}.h")
            with patch.object(t, "output", folder, create=True):
                t.stitch(set(keys))
            a, b, c, d = [np.fromfile(folder / "n" / f"{key}.h", "<u2").reshape(513, 513) for key in keys]
            np.testing.assert_array_equal(a[:, -1], b[:, 0])
            np.testing.assert_array_equal(c[:, -1], d[:, 0])
            np.testing.assert_array_equal(a[-1], c[0])
            np.testing.assert_array_equal(b[-1], d[0])

    def test_level_across_a_street_preserve_grade_and_join_highway(self):
        # The slope across a street must disappear without losing the climb.
        road = np.zeros(257, ROAD)
        road["x"] = 512
        road["z"] = np.arange(257) * 4
        road["y"] = 20 + road["z"] * 0.07
        road["grade"] = 0.07
        tree = cKDTree(np.c_[road["x"], road["z"]])
        z, x = np.mgrid[:513, :513] * 2
        initial = 20 + z * 0.07 + (x - 512) * 0.035
        line = LineString([(300, 10), (300, 1010)])
        rows = [(line, {"c": 3, "w": 8, "walk": [2, 2]})]
        with (
            patch.object(t, "raw_ground", return_value=initial),
            patch.multiple(t, create=True, road_tree=tree, route=road, half=np.full(len(road), 6)),
        ):
            h = t.surface("0_0", rows) * 0.025 - 60
        self.assertLess(np.ptp(h[200, 147:154]), 0.03)
        self.assertAlmostEqual(h[300, 150] - h[200, 150], 14, delta=0.03)
        self.assertLess(np.max(abs(h[::2, 256] - road["y"])), 0.015)

    def test_apron_does_not_move_carriageway(self):
        grid = np.full((513, 513), 10.0)
        grid[:, 250:260] = 15.0
        fixed = np.zeros_like(grid, dtype=bool)
        fixed[:, 254:256] = True
        t.grade_limit(grid, np.ones_like(fixed), fixed)
        self.assertLess(np.abs(np.diff(grid, axis=1)).max(), 1.1)
        np.testing.assert_array_equal(grid[fixed], 15)

    def test_packed_header_size_and_use(self):
        self.assertEqual(t.HEADER.size, 19)
        self.assertEqual(t.usage({"building": "apartments", "shop": "bakery"}, {}), 4)
        self.assertEqual(t.usage({}, {"use_definition": "Commercial Retail"}), 3)
        self.assertEqual(t.usage({"building": "greenhouse"}, {}), 12)

    def test_budget_keeps_vehicle_streets_and_indexes(self):
        path = {"c": 0, "n": "", "p": [30, 10, 150, 10]}
        data = {
            "streets": [path] * 3800 + [{"c": 3, "n": "Judah Street", "p": [2, 4, 2, 90]}],
            "trees": [],
            "nodes": [{"st": [3800]}],
        }
        stats = Counter()
        with patch.object(t, "south_tree", cKDTree([[0, 0]]), create=True):
            t.limit(data, np.zeros(2), stats)
        self.assertLessEqual(len(t.compact(data)), 120000)
        self.assertEqual(data["streets"][data["nodes"][0]["st"][0]]["n"], "Judah Street")


if __name__ == "__main__":
    unittest.main()
