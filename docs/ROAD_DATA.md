# Road data

What `tool/get_road_data.sh` puts in `route_data/`, and what `tool/route/` writes. Numbers are little-endian.

**Coordinates.** x is metres east (UTM zone 10 easting − 500,000), z is metres south (4,000,000 − northing), y is metres above the sea. A place on the road is `s`, metres from the start at the Golden Gate, southbound.

| File | What |
| --- | --- |
| `road.bin`, `road.json` | The southbound road every 4 m: position, heading, grade, curvature, bank, lanes, shoulder, speed limit, kind (open, bridge, tunnel, town). `road.json` lists the fields and their offsets. |
| `north.bin` | The northbound road where it runs on its own, in the same layout. `northSections` in `road.json` says which part belongs where. |
| `features.json` | Bridges, tunnels, towns, places, turnouts, side roads, guard rails |
| `towns.json` | Name, style, population and stretch of road of each town |
| `beaches.json` | The ten beaches: the track down from the highway and the line of sand |
| `index.json` | Every ground square with its lowest and highest point, and credits |
| `n/<ix>_<iz>.*` | Ground near the road, in squares of 1,024 m. `ix` is x / 1024 rounded down, `iz` the same for z. |
| `f/<ix>_<iz>.*` | Distant ground, in squares of 8,192 m: only `.h` (129 × 129, 0.03 m steps) and `.jpg` |

## One ground square

| File | What |
| --- | --- |
| `.h` | Heights, 513 × 513 Uint16, every 2 m: metres = value × 0.025 − 60. Edges are identical in neighbouring squares. |
| `.jpg` | Aerial photo, with the highway and water painted out |
| `.c` | 256 × 256, every 4 m: photo colour in three bytes, then the ground class: 0 water, 1 bare soil or sand, 2 rock, 3 grass, 4 scrub, 5 trees, 6 paved or gravel, 7 pond. On sea the first byte is how near the shore is: 255 × e^(−metres / 28). |
| `.s.png` | Squares with sea. On water: foam, shallows, distance from shore. On land: how far up the sand, and whether it is sand. |
| `.p` | Plants, 12 bytes each: Uint16 x and z (1/64 m), Uint16 height in cm, then bytes for kind (1 scrub, 3 broad tree, 4 pine or cypress, 5 redwood or fir, 6 eucalyptus), turn, red, green, blue, spare |
| `.w` | Ponds: six Uint16 each, a rectangle x0, x1, z0, z1 in metres, the height of the water as in `.h`, and its colour (565) |
| `.st` | Streets, as JSON (below) |
| `.bl` | Buildings (below) |
| `.b`, `.hs` | Building outlines from the first build step, and a compact copy used if a square has no `.bl` |

## `.st`: streets and what stands on them

Coordinates are metres from the square's corner, x east and z south.

```
{"v":1,
 "streets":[{"n":"Judah Street","c":3,"w":15.2,"l":[1,1],"one":0,"park":[1,1],"walk":[3.6,3.6],"med":0,"tram":1,"grade":1,"p":[x,z,x,z,...]}],
 "nodes":[{"k":"cross","x":0,"z":0,"st":[0,3],"sig":1,"zebra":15,"stop":0}],
 "things":[{"k":"lamp","x":0,"z":0,"h":1.57,"t":"text"}],
 "trees":[[x,z,height,crown,kind]],
 "areas":[{"k":"park","n":"name","p":[...]}],
 "fences":[{"k":"wood","h":1.2,"p":[...]}]}
```

`c` is the class: 5 highway, 4 main, 3 connector, 2 local street, 1 service road or alley, 0 path. `l` is lanes each way, `park` parked cars left and right, `walk` pavement widths, `med` the median (0 painted, 1 kerb, 2 planted, 3 barrier), `zebra` one bit for each painted crossing. The ground in `.h` is already levelled across each street.

## `.bl`: buildings

`BL01`, Uint16 count, then for each building:

| Type | What |
| --- | --- |
| Float32 | Height of the ground at its base |
| Uint16, Uint16 | Wall height and height of the ridge above it, cm (0 is a flat roof) |
| Uint8 | Use: 0 house, 1 row house, 2 flats, 3 shop, 4 shop with flats above, 5 office, 6 hotel or motel, 7 fuel station, 8 supermarket, 9 school or public, 10 church, 11 barn or shed, 12 greenhouse, 13 industrial, 14 hospital, 15 landmark with its own model |
| Uint8, Uint16 | Floors, year built (0 is unknown) |
| Uint8 | Town, an index into `towns.json` |
| Uint8 | Flags: 1 shares its left wall, 2 its right, 4 corner lot, 8 garage, 16 far from the road |
| 3 × Uint8 | Roof colour |
| Uint8, Uint8 | Which edge faces the street, number of corners |
| 2 × Int16 for each corner | x and z in 1/16 m, anticlockwise seen from above |

## Licence

Roads, streets, places and most buildings are © OpenStreetMap contributors, under the [ODbL](https://opendatacommons.org/licenses/odbl/1-0/). If you publish something made from this database, credit them and keep changes to the database under the same licence. Elevation and aerial photos are public domain. The full list is in [CREDITS.md](CREDITS.md).
