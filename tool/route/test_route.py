"""Local regression tests independent of the shared downloads."""

import unittest

import numpy as np
from buildings import footprint, height
from common import PLANT, ROAD, geographic, world
from elevation import reject_invalid
from road import profile, tangent


class RouteTest(unittest.TestCase):
    def test_frames_and_records(self):
        self.assertEqual(ROAD.itemsize, 52)
        self.assertEqual(PLANT.itemsize, 12)
        self.assertEqual(ROAD.fields["lanesSouth"][1], 48)
        lon = np.array([-122.47272, -121.902, -121.18545])
        lat = np.array([37.78632, 36.371, 35.64388])
        x, z = world(lon, lat)
        self.assertTrue((np.diff(z) > 0).all())
        np.testing.assert_allclose(geographic(x, z), (lon, lat), atol=1e-8, rtol=0)

    def test_tight_right_bend(self):
        angle = np.arange(14) * 0.25
        xy = np.column_stack((16 * (1 - np.cos(angle)), -16 * np.sin(angle)))
        heading, k = tangent(xy)
        np.testing.assert_allclose(np.unwrap(heading)[1:-1], angle[1:-1], atol=1e-8)
        np.testing.assert_allclose(k, 1 / 16, atol=1e-8)
        np.testing.assert_allclose(tangent(xy[::-1])[1], -1 / 16, atol=1e-8)

    def test_sparse_dem(self):
        a = np.full((32, 32), 4.0)
        a[8, 8] = -1e30
        a[9:12, 9:12] = 350
        a[23, 23] = 150
        a[21, 21] = 45
        b = reject_invalid(a)
        self.assertTrue(np.isnan(b[5:12, 5:12]).all())
        self.assertTrue(np.isnan(b[23, 23]))
        self.assertEqual(b[8, 12], 4)
        self.assertEqual(b[21, 21], 45)

    def test_grade_separation(self):
        h = np.full(200, 20.0)
        h[40:80] = -10
        h[110:150] = 150
        kind = np.zeros(len(h), dtype=int)
        kind[40:80] = 1
        kind[110:150] = 2
        np.testing.assert_allclose(profile(h, kind, np.full(len(h), 25.0)), 20.0)

    def test_building(self):
        area, center = footprint(np.array([[0, 0], [0, 10], [6, 10], [6, 0]]))
        self.assertEqual(area, 60.0)
        np.testing.assert_allclose(center, [3, 5])
        self.assertEqual(height({"height": "20 ft", "building:levels": "8"}, area), 6.1)
        self.assertEqual(height({"building:levels": "2"}, area), 6.2)
        self.assertEqual(height({"building": "garage"}, area), 3.0)


if __name__ == "__main__":
    unittest.main()
