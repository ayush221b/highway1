"""Check shipped LM01 files without Blender or a GPU."""
import json
from pathlib import Path
import struct
import unittest

ROOT = Path(__file__).resolve().parents[2]
ASSETS = ROOT/'assets/world/landmarks'


class ShippedLandmarks(unittest.TestCase):
    def check_mesh(self, path, level):
        data = path.read_bytes()
        cursor = 0

        def read(layout):
            nonlocal cursor
            values = struct.unpack_from('<'+layout, data, cursor)
            cursor += struct.calcsize('<'+layout)
            return values

        magic, *bounds, blocks, faces = read('4s6fII')
        self.assertEqual(magic, b'LM01')
        self.assertTrue(all(v>0 for v in bounds[3:]))
        self.assertEqual(blocks>0, level==0)
        for _ in range(blocks):
            n, lo, hi = read('Bff')
            self.assertGreaterEqual(n, 3)
            self.assertGreater(hi, lo)
            cursor += 8*n
        remaining = faces
        while remaining:
            count, batch = read('HH')
            self.assertTrue(0<batch<=min(1536, remaining))
            cursor += 6*count
            for _ in range(batch):
                a,b,c,d,paint = read('4HB')
                self.assertLess(max(a,b,c,d), count)
                self.assertLess(paint, 96)
                self.assertEqual(len({a,b,c}), 3)
            remaining -= batch
        self.assertEqual(cursor, len(data))
        return faces

    def test_bridge_lots(self):
        # Measured centres in the deck frame. Map extrusions at these
        # positions used to put residential windows on the anchorages.
        gate = json.loads((ASSETS/'sites.json').read_text())['gate']
        def replaced(x,z):
            return any(min(r[::2])<x<max(r[::2]) and min(r[1::2])<z<max(r[1::2])
                       for r in gate['footprints'])

        for x,z in [(-21,-1084),(22,-1084),(-3,-1036),(15,-984),
                    (75,-636),(34,1020),(-15,1096),(-8,1152)]:
            self.assertTrue(replaced(x,z),(x,z))
        for x,z in [(83,1120),(-18,1440),(-59,1396)]:
            self.assertFalse(replaced(x,z),(x,z))

    def test_street_outlines_match_near_meshes(self):
        if __package__:
            from .street_index import street_index
        else:
            from street_index import street_index
        self.assertEqual((ASSETS/'streets.idx').read_bytes(), street_index(ASSETS))

    def test_catalog(self):
        catalog = json.loads((ASSETS/'sites.json').read_text())
        self.assertEqual(len(catalog), 31)
        self.assertLess(sum(p.stat().st_size for p in ASSETS.iterdir()), 15_000_000)
        for name, site in catalog.items():
            with self.subTest(site=name):
                self.assertGreater(site['reach'], site['radius'])
                files = [ASSETS/f'{name}{i}.bin' for i in range(3)]
                self.assertLess(sum(f.stat().st_size for f in files), 2_000_000)
                near, mid, far = [self.check_mesh(f,i) for i,f in enumerate(files)]
                self.assertGreater(near,mid)
                self.assertGreater(mid,far)
        self.assertEqual(len(list(ASSETS.glob('*.bin'))), 3*len(catalog))


if __name__ == '__main__':
    unittest.main()
