# Coastal buildings

Regenerate the three Blender assets in `assets/world/` from the repository root with Blender 5.3. For a survey check, set `TOWN_SAMPLE` to a route directory containing `towns.json` and `n/*.bl`. The tests compare the signed area of each roof with the area of its footprint.

```sh
mkdir -p .work
blender --factory-startup -b --python-exit-code 1 -P tool/houses/bake.py
TOWN_SAMPLE="$ROUTE/town_sample" flutter test tool/houses/houses_test.dart
```

The Blender meshes use the middle of the sill as the pivot. Each is one metre wide and high. Depth stays in metres, even on narrow lots. HPT1 carries named face lists, paint, surface role and a flag indicating whether a part folds back onto a wall. The first twelve models share the order of Dart's `Opening` enum and the print atlas. Check that order when adding a window.

The elevation bake projects each triangle onto a depth buffer. Red holds surface value, green holds the glazing mask and blue holds relief. The other atlas stores ten tiling finishes. The channels hold grazing light, broad stain and narrow runoff respectively. Irregular stones use the two closest points in a warped, repeating Voronoi field. The remaining six cells hold displays, blinds and counters. They shift behind the shop glass with the viewing angle. Both images are data textures baked in Blender.

At load, `PartAtlas` packs 32 faces per row of a 192 × 128 floating-point texture. Six texels store the four corners, normal with surface type and linear paint with the retraction flag. Triangles repeat the last corner. Each instance refers to one row and carries the room seed in the fractional part of that index. This lets a tile draw its different parts with one mesh and material. The shader and Dart constants must agree on the texture dimensions.

## Shop signs

The 256 invented names in [lettering.py](lettering.py) include 160 independent stores and six groups of 16 specialist signs. To reproduce the bake, use Python with Pillow and place these SIL Open Font License faces in a scratch folder. The fourth face is the game's Overpass. Only the resulting mask sheet is shipped for shop lettering.

| Source | Local filename |
| --- | --- |
| [Libre Caslon Text](https://github.com/google/fonts/blob/main/ofl/librecaslontext/LibreCaslonText%5Bwght%5D.ttf) | `librecaslontext.ttf` |
| [Lobster](https://github.com/google/fonts/blob/main/ofl/lobster/Lobster-Regular.ttf) | `lobster.ttf` |
| [Oswald](https://github.com/google/fonts/blob/main/ofl/oswald/Oswald%5Bwght%5D.ttf) | `oswald.ttf` |

```sh
python3 tool/houses/lettering.py .work/fonts
```

Each 432 × 80 cell carries three independent ink masks in RGB. Lettering goes on painted parapets, framed fascia boards and panels suspended from iron arms. A directory shared across loaded tiles checks each tenant's world position against all signs within one kilometre. Names stay assigned for the drive, including when a tile is reloaded. A fresh drive can load neighbouring tiles in a different order and resolve name conflicts differently.

The forecourt is sampled after the street graph publishes its sidewalks. The landing supports the pots at door height on sloping lots and tapers to the first walk or road surface. Where no street is mapped within 32 m, the entrance apron extends 3.25 m. Grass and scrub avoid both the apron and a three-metre buffer around the complete frontage. The tree layer remains independent.

## From survey to street

[BL01](../../docs/ROAD_DATA.md) coordinates are signed sixteenths of a metre. `HousePlan` rotates the ring to put the street edge first. The game uses that ring for both collision and rendering. Height above the wall plate comes from the ridge field. Clipping the roof slopes against the triangulated footprint keeps light wells open.

A year of zero selects an estimate around the local building period. Shop names, tenants and most paint colours are illustrative. Small number plates have been removed. A tile-local palette checks nearby fronts to reduce repetition. Older packs without the survey use the original road-facing estimate.

On Half Moon Bay’s Main Street the BL01 “far” bit describes distance from the highway. The driver can also visit the street itself. `HousePlan.forDisplay` checks the street-facing edges and the inset forecourt on the surveyed block. It opens the recorded shops and fuel station at their given heights. Only undated, one-level house outlines with the local default 2.33 m wall and 0.78 m ridge are candidates for inferred commercial use and height. Inferred flats and shop divisions are modelling choices. No footprint is added and the decoder still returns the original records.

The wall carries the same elevation as the nearby instance. From 44 to 68 m the detailed frames retract into it. Relief in the print fades from 310 to 400 m. Every 14 m the moving camera requests a new part buffer within 96 m. That leaves 14 m for streaming beyond the blend and refresh interval. The walls and roofs stay in the tile. Only their simplified silhouettes enter the shadow pass, without trim or instanced fittings.
