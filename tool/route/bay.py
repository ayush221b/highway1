"""San Francisco Bay bathymetry and the ebb through the Golden Gate."""

from functools import lru_cache

import numpy as np
from PIL import Image
from scipy.ndimage import map_coordinates

from common import RAW, fetch, world

DEM = "https://gis.ngdc.noaa.gov/arcgis/rest/services/DEM_mosaics/DEM_all/ImageServer/exportImage"
BED = RAW / "golden_gate.tif"
# Centre of the first pixel, in the same UTM frame as the road.
X0, Z0, STEP = 32768, -206592, 16


def download():
    fetch(BED, DEM, dict(bbox="532760,4173832,565528,4206600", bboxSR=26910, imageSR=26910,
                         size="2048,2048", format="tiff", pixelType="F32",
                         interpolation="RSP_BilinearInterpolation", f="image"),
          size=(2048, 2048), timeout=100)


@lru_cache(1)
def relief():
    with Image.open(BED) as im:
        return np.asarray(im)


def soundings(x, z):
    east, south = np.meshgrid((x - X0) / STEP, (z - Z0) / STEP)
    return map_coordinates(relief(), [south, east], order=1, mode="nearest")


def channel(x, z, sea, distance, height):
    """Red is relative flow, green is depth in 120ths, blue is shore damping.

    Model a westward ebb strongest in the throat of the strait. Use measured
    depth offshore and ease to the finer coastline at the edge of the water.
    The u16 ground grid bottoms out at -60. Retain full depth for shading.
    """
    bed = soundings(x, z)
    blend = np.clip(distance / 45, 0, 1)
    depth = np.where(sea, np.maximum(.4, -height + blend * (height - bed)), 0)
    x0, z0 = world(-122.4786, 37.8199)
    along = (x[None, :] - x0) / 3200
    across = (z[:, None] - z0) / 930
    flow = np.exp(-along**2 - across**2) * np.clip(depth / 50, 0, 1)
    return np.where(sea, -np.minimum(depth, 59.9), height), flow, depth / 120
