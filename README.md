# Highway 1

Drive the real California Highway 1, from the Golden Gate Bridge to Hearst Castle, in a browser. 213 miles of the actual road, built from survey elevation, aerial photos and OpenStreetMap, with a car that behaves like one.

**[Play it in your browser](https://ayushshekhar.com/play/highway1/)** on a computer, [watch the trailer](https://www.youtube.com/watch?v=k89Mk-B62b4), or [read how it was made](https://ayushshekhar.com/blog/driving-highway-1-in-flutter/).

Built by **Ayush Shekhar**.

It is written entirely in **Flutter**, drawn with [Flutter Scene](https://pub.dev/packages/flutter_scene), and runs in Chrome as WebAssembly.

![A red sports car on Bixby Creek Bridge in evening light](docs/pictures/title.jpg)

| | |
| --- | --- |
| ![The coast of Big Sur](docs/pictures/big-sur.jpg) | ![The Golden Gate Bridge](docs/pictures/golden-gate.jpg) |
| ![Driving through the waves at Monterey State Beach](docs/pictures/beach.jpg) | ![Redwoods in Big Sur](docs/pictures/redwoods.jpg) |
| ![Story mode, with its ten chapters](docs/pictures/story.jpg) | ![The map, on the way out of San Francisco](docs/pictures/map.jpg) |

## Run it yourself

You need [Flutter](https://docs.flutter.dev/get-started/install) 3.47 or newer, Python 3 and Chrome, on a Mac or Linux.

```
git clone https://github.com/ayush221b/highway1.git
cd highway1
./play.sh
```

The first time, this downloads the road (1.1 GB, 1.6 GB unpacked) and builds the game (a minute or two). After that it starts at once on http://127.0.0.1:8111/.

To play on a phone or tablet on the same Wi-Fi, run `./phone.sh` and open the address it prints. It is a heavy game; recent phones only.

| | Keyboard | Gamepad |
| --- | --- | --- |
| Steer | Left and Right, or A and D | Left stick |
| Accelerate, brake (hold to reverse) | Up and Down, or W and S | Right and left triggers |
| Handbrake | Space | A |
| Shift up, down (manual) | E, Q | Right and left bumpers |
| Change camera | C | Y |
| Look behind | B | Left stick press |
| Back on the road | R | B |
| Map | M | |
| Photo mode | P | View |
| Travel by map, or go to the next scenic drive, when it is offered | J | X |
| Pause, or go back | Esc | Menu |
| Menus | Arrow keys, then Enter | D-pad, then A |
| On the map | Arrows for the next place, W A S D to move, + and − to zoom, C for your car, L for all places | |
| Photo camera | Arrow keys, + and −, H to hide the buttons, Enter to save | |

## What is in it

- **The whole road.** Real bends, hills, bridges, tunnels, towns and coastline.
- **Two drives with the most detail.** Golden Gate to Pigeon Point, through San Francisco, Devil's Slide and Half Moon Bay. Then Carmel to McWay Falls, through Big Sur. The rest of the road comes from map data alone and is plainer.
- **A map that knows the way.** 75 places along the route with pictures. Pick one and the game guides you there, and shows how far you have come.
- **Saved trips.** Three of them, saved as you drive. Export one to a file to keep it or move it to another computer.
- **Scenic drives.** The nine loveliest parts of the road, 3 to 12 minutes each, in the light that suits them. Pick one, or drive them all in an hour.
- **Story mode.** Mrs Hudson's car has to get to Hearst Castle. Ten short chapters, each with one simple aim, and a few words from her before every one.
- **A real car.** Tyres, suspension, weight, gears and nine kinds of ground, simulated 240 times a second. Slide it and the tyres smoke and mark the road; lean on a wall and it throws sparks. Help with steering for people on a keyboard, which you can switch off.
- **Ten beaches.** Follow a brown sign down to the sand at Pacifica, Pescadero, Monterey and seven more. Tyre tracks last until a wave takes them. Wade in too far and the engine coughs, then the sea takes the car.
- **Damage.** Dents where you hit things, scratched paint, broken lamps, and a car that drives worse until you repair it. Hit something hard enough and it is wrecked.
- **A day and its weather.** Sunrise to starlight, marine fog, high cloud and rain.
- **An opening film**, shot live in the game's own world and cut to its own music.
- **Photo mode**, five cameras, traffic, free driving from any place on the route.

And one thing we will not explain. The car knows.

## How it works

[docs/HOW_IT_WORKS.md](docs/HOW_IT_WORKS.md) covers the road data, drawing 213 miles without stutter, the car, and the tests.

| Folder | What |
| --- | --- |
| `lib/core` | The road, the ground beside it, the surface under the wheels. Pure Dart. |
| `lib/sim` | Car physics, damage, traffic, the car that drives itself. Pure Dart. |
| `lib/game` | The game that joins it together: story, collisions, cameras, opening film |
| `lib/world`, `assets/materials` | Drawing: ground, sea, plants, road, buildings, cars, sky |
| `lib/audio`, `lib/ui` | Sound, music, menus and displays |
| `tool` | Building the road data, the art, and test tools |
| `test` | Unit tests, and drives of the real road |

```
flutter test                                  # everything; road tests need route_data/
npm install --prefix tool puppeteer-core      # once, for the browser tests (macOS)
node tool/play_test.mjs build/game shots      # plays the built game with real key presses
```

To rebuild the road data from the public sources yourself, see [tool/route/README.md](tool/route/README.md). The downloads take about an hour. [docs/ROAD_DATA.md](docs/ROAD_DATA.md) explains every file, if you want to use the data for something else.

## Known limits

- Chrome on a computer is what it is made for. Safari is barely tested, and phones run it but not smoothly yet.
- Building shapes are real, but heights and fronts outside mapped data are informed guesses.
- Look closely and some grass and trees are flat cards, and shop windows are shallow.

## Privacy

The game keeps your progress, settings and a small log in your own browser. It sends nothing anywhere. The page on ayushshekhar.com counts its visits, without cookies; a copy you run yourself counts nothing.

## Licence and credits

The code is [MIT](LICENSE). The map data, car model, pictures and fonts have their own terms. Map data © OpenStreetMap contributors, [ODbL](https://www.openstreetmap.org/copyright). Elevation from USGS and aerial photos from USDA and USGS, public domain. Car model by Darmstadt Graphics Group, CC BY 4.0. Everything else is listed in [docs/CREDITS.md](docs/CREDITS.md).

This is a fan project about a road. It is not connected with Caltrans, the State of California or Hearst Castle.
