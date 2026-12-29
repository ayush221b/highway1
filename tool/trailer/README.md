# The trailer

Every shot is the game. A script in the page drives the car and holds the camera (`lib/game/stage.dart` is the door it comes in by), time stands still between drawings, and 4 to 30 drawings are added up for each frame, so the blur is real.

| File | What it does |
| --- | --- |
| `shots.js` | Every shot: where, what time of day, what the driver does, where the camera is |
| `crew.js` | The stunt driver, the camera rigs and the shutter |
| `film.mjs` | Films shots of a built game: `node film.mjs <build> <folder> size=2560x1072 sub=14 drift` (`still=0.5,1.2` for pictures only) |
| `edit.json`, `cut.py` | Which shot is on which beat of the music, and the cutting |
| `look.py`, `finish.py`, `grades.json` | One film look for all shots, and small corrections for some |
| `titles.py` | The words |
| `sound/music.json`, `sound/music.py` | What the music should be. ElevenLabs plays it |
| `sound/beats.py` | Finds the beats in a piece of music |
| `sound/score.txt`, `sound/mix.py` | Which car, wave and gust is heard when, and the mix |
| `sound/recordings.txt` | The recordings that needs, and where they come from |
| `copies.sh` | Smaller copies for the web |

It needs Chrome, `puppeteer-core` in `tool/`, ffmpeg, and Python with numpy, scipy and Pillow.

```
node film.mjs ../../build/game clips size=2560x1072 $(node -e "import('./shots.js').then(m => console.log(Object.keys(m.shots).join(' ')))")
python3 sound/mix.py edit.json recordings music.wav sound.wav
python3 cut.py edit.json ../../assets/fonts/Overpass.ttf sound.wav trailer.mp4 clips
```
