# SR 1 road and buildings

Use Python 3.12 with NumPy, SciPy and Pillow. Run from the repository root with
the virtual environment active. Results go to
`route_data/`. No credentials are needed.

## Extending the Lake Street release

Work in a fresh `next/` directory under the Lake Street dataset. On APFS,
clone the cache and existing tiles once. Keep the original dataset in place.
The incremental builder checks every southbound x and z against that copy
and reads the original building stations on each run.

```sh
export ROUTE_ROOT="$PWD/route_data/next"  # adjust to the local dataset
mkdir "$ROUTE_ROOT"
cp -cR "$ROUTE_ROOT"/../{raw,n,f,index.json} "$ROUTE_ROOT/"
export ROUTE="$ROUTE_ROOT"  # Dart tests and the preview server
```

Run the following steps in order in the local build queue with this environment.

```sh
python3 tool/route/elevation.py
python3 tool/route/road.py
python3 tool/route/sources.py gate dem naip usgs
python3 tool/route/footprints.py gate
python3 tool/route/extend.py
python3 tool/route/stitch.py
python3 tool/route/check.py --issues
```

The Vista Point parking loop feeds northbound traffic. The driving origin is
on southbound US 101 alongside it, at the Alexander Avenue merge. `landmarks.py`
keeps the overlook itself as the map pin. A place's `x,z` locate the landmark.
Its `s` locates the driver on the route. Look up `Lake Street` for the old
origin. The prefix alone is rounded to a whole number of 4 m intervals.
Old saves use `position`, converted once to `position.gate` at load time.

The Golden Gate Bridge has one six-lane record per station. Its feature
includes the movable median and colour, the two tower stations projected
from OSM relation 19109535, and their midpoint. The deck profile approximates
the [main span clearance](https://www.goldengate.org/bridge/history-research/statistics-data/design-construction-stats/).
At the toll plaza, side roads retain OSM IDs and layers. For the
[four-lane MacArthur Tunnel](https://catc.ca.gov/-/media/ctc-media/documents/programs/baseline-agreements/2025-10/04-2y780-baseline-agreement-new.pdf#page=56),
`centreOffset` locates the bore in metres to the right of the southbound
line. A negative value shifts the centre to the left.

The sea surface is at zero. For near tiles flagged `tidal`, RGB in `.s.png`
encodes relative westward ebb strength, depth divided by 120 m and shore
damping. Flow is a spatial model of an ebb tide. Depth samples come from
the NOAA NCEI elevation mosaic on a 16 m grid, blended into the 2 m shore.
The terrain grid stops at −59.9 m while the texture preserves deeper water.

## Last steps, in this order

```sh
python3 tool/route/levels.py    # bridge and tunnel at Devil's Slide; does nothing the second time
python3 tool/route/beaches.py   # sand, tracks and shelves; starts from its copies in raw/steep
python3 tool/route/check.py     # always, after any change
```

`beaches.py` stops if high ground moved or two squares of ground no longer meet.

## Road handoff

```sh
python3 tool/route/elevation.py
python3 tool/route/osm.py
python3 tool/route/road.py
python3 tool/route/check.py --road
```

The first two commands download the relation, 3DEP blocks and Overpass context.
Completed responses stay in `raw/` between runs. Overpass queries run serially.
If the primary host is unavailable, setting `OVERPASS_MIRROR=1` selects the
public Overpass instance at overpass.private.coffee for uncached queries.

The pipeline traces OSM relation 2453569 in each travel direction. The end
points in `pathway.py` are mapped way boundaries. A routing failure after a map
edit requires reviewing the new way geometry. The pipeline never fills a gap
with a straight line.

World coordinates are metres in NAD83 / UTM 10N with 500000 subtracted from
easting and northing subtracted from 4000000. `road.json` defines little-endian
52-byte records. Multiply the record index in `road.bin` by four for southbound
station in metres. Each half-open southbound interval in `northSections` refers
to an independent run of `count` records starting at index `first` in
`north.bin`. North records are stored southwards with independently measured
4 m spacing. Do not interpolate across runs.

Heading follows the chord through the two neighbouring stations. Curvature is
the signed inverse radius through the same three points. Tight turns can exceed
six degrees per sample. The checker independently compares both fields with the
stored coordinates. Vertical fitting uses bare-earth samples except at bridges
and tunnels. At-grade terrain must follow the fitted alignment, including both
carriageways. Raw ground can include abutment cuts, slides or older road beds.

## Buildings

Run each stage with its corresponding NAIP crops available in `raw/naip/`.
The image job needs access to the same shared cache and uses at most four
processes. 
```sh
python3 tool/route/footprints.py bigsur
python3 tool/route/buildings.py bigsur
python3 tool/route/check.py --buildings --bigsur
python3 tool/route/footprints.py all
python3 tool/route/buildings.py all
python3 tool/route/check.py --buildings
```

Each near tile gets a JSON list in `n/{ix}_{iz}.b`, including an empty list
when appropriate. Each outline is owned once, by the tile of its polygon
centroid. Coordinates are absolute world `[x,z]` pairs. Each row carries the
nearest station `s`, height in metres, `roofColor` as sRGB hex, and boolean
`pitched` and `city` hints. Mapped heights take precedence over levels and
estimates by footprint area. The colour comes from interior photo pixels.
Courtyards are excluded from colour sampling. The game accepts a single outer
ring per building. The cached OSM geometry retains the inner rings.

## Integrated checks

The tile producer supplies terrain, imagery, surf, ground classes, plants and
the index. Run `python3 tool/route/check.py --bigsur` for the first region and
`python3 tool/route/check.py` for the full corridor. These checks read the
published files without changing them. The size excludes downloads. The
checker compares edges at 1 cm tolerance and samples the near grid bilinearly
at each at-grade road station, including the independent northbound runs.
It accepts the renderer's double-resolution JPEGs and checks the indexed
resolution when present. Add `--issues` to save every failing road sample and
the worst vertex on each mismatched edge in `.work/terrain-issues.json`. The
sample number is a record index in the indicated carriageway file.

`python3 tool/route/preview.py` writes six annotated mosaics to
`.work/previews/`. The thin orange line is the southbound trace. The command
reports any fallback to raw NAIP when a published photo is absent.
