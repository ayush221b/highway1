# How it works

Everything on screen is Flutter: Dart compiled to WebAssembly, drawn by [Flutter Scene](https://pub.dev/packages/flutter_scene) on WebGL 2. There is no game engine underneath and no server beyond one that hands out files.

## The road

`tool/route/` turns public data into something you can drive:

1. The route is relation 2453569 in OpenStreetMap, traced once in each direction, because much of the highway is divided.
2. Heights come from the USGS 3D Elevation Program (1 to 10 m apart). A smooth vertical curve is fitted to the road, so it has no survey noise, and bridges and tunnels ignore the ground. The survey has no bridge decks in it, so the bridge at Devil's Slide takes its height from raw laser points instead (`levels.py`).
3. Ground is cut into 1,024 m squares with a height every 2 m, an aerial photo, a ground class every 4 m, trees found in the photo, and buildings. Larger 8 km squares cover the distance.
4. Ponds are found by looking for ground that is exactly level.
5. Beaches get a slope to the water, a shelf to wade on and a track from the highway (`beaches.py`). On squares of sea, the red byte of a `.c` file is how near the shore is, so that things float on the waves that are drawn. On land, the surf map's red and green say how far up the sand a place is and whether it is sand.

The result is about 1.6 GB, which is why it is a download and not in git. The game loads only what is near you.

## Drawing 213 miles

- **Ground** is a flat grid. The vertex shader lifts it to the heights stored in a texture, so a new square costs one upload and no meshes. Grids get coarser with distance (`lib/world/patches.dart`).
- **The road shapes the ground**, not the other way round. Near the road, ground is cut or filled to meet the pavement, may not rise over any carriageway, and eases back to the real slope (`lib/core/road_bed.dart`).
- **Streets press the ground down.** Paving meets the ground only at its own corners, so bumps in between would grow grass through the asphalt. Once a square's streets are built, the ground under them is lowered just out of sight (`StreetBed` in `lib/world/street/street_paving.dart`).
- **Exact far from home.** Positions are doubles. Everything drawn is relative to an origin that moves with the car, because 32-bit numbers would shake 300 km from the start.
- **No stutter.** Building scenery is written as `sync*` generators that `lib/world/work_queue.dart` runs a couple of milliseconds a frame.
- **Grass, scrub and trees** are instanced cards, coloured from the photo beneath them.
- **Roads, buildings, sea and sky** are `.fmat` materials in `assets/materials/`. Road wear, cracks, paint and wheel tracks are computed in the shader from the distance along the road.

## How much to draw

`lib/game/frame_pace.dart` has five picture levels, each with a most in pixels rather than a share of the screen. Auto starts from the graphics chip's name, watches the last 0.4 seconds of frames, and changes level before it ever caps the frame rate. `lib/world/light_sets.dart` tells the shader build which lights the game has; the shaders are up to 40% cheaper for it. Open the game with `?speedcheck=1` to see how it runs on your machine.

## The car

`lib/sim/car/` is a small rigid-body simulation in plain Dart, stepped 240 times a second:

- each wheel is a ray with a spring, damper, anti-roll bar and a tyre model with combined slip and relaxation length;
- engine, clutch, seven gears, limited-slip differential, anti-lock brakes, stability control;
- nine surfaces, dry or wet.

`driver_assist.dart` turns on/off keys into something a car can use: a key asks for sideways force, not wheel angle, and helps you follow the bend you are in.

The car is drawn a fraction of a tick ahead of the simulation (`Car.drawn`). Without that, a 100 Hz screen shows a tremble.

## Water

`lib/core/sea.dart` repeats the waves of the water shader in Dart. `lib/sim/car/water.dart` stands eight columns of bodywork in them: each is lifted, dragged and slowly filled. Nothing tells the car to float or sink; it follows from the water that gets in. `lib/world/cars/wheel_marks.dart` draws tracks, dust, tyre smoke, spray, sparks and foam as a few sets of instanced cards.

## Hitting things

What you see is what you hit. Rails, dividers, poles, signs, walls, trees and houses are placed by the same functions for drawing and for collisions (`lib/world/roadside/placement.dart`, `lib/game/collisions.dart`). Wheels stand on whatever is on top at that spot (`lib/core/drive_surface.dart`).

## Tests worth stealing

- `test/full_route_test.dart` drives all 213 miles with the real physics in about fifteen seconds.
- `test/ground_data_test.dart` checks that all ground squares meet and that no ground shows through a street.
- `test/ground_fit_test.dart` checks at 246,000 points that wheels touch what is drawn.
- `test/on_the_road_test.dart` checks where tyres are drawn and swerves the car into the scenery 420 times.
- `test/key_driver_test.dart` drives with nothing but arrow keys and a human reaction time.
- `tool/play_test.mjs` and `tool/feel_test.mjs` play the built game in Chrome with real key presses.

Those need `route_data/`; without it they are skipped.

## Lessons

- The first version passed every test and drove badly. The tests followed a perfect line with an analogue wheel and no ground loaded. Test what a player sees and does.
- Assigning `scene.environmentSettings` in Flutter Scene replaces the sky, its lighting and the sun. Put them inside it.
- A step that changes a gigabyte of ground needs a check that looks at all of it. One of ours quietly cut the hills behind every beach, and pictures of three nice places looked fine.
- A loop count is not a frame rate. Use the frame's own timestamp.
- Material names must be unique across all `.fmat` files.
