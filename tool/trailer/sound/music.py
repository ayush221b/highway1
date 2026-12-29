"""Asks ElevenLabs for the music in music.json. usage: ELEVENLABS_API_KEY=... music.py <plan.json> <out.pcm> [seed]
The trailer has seed 12, from its third beat: ffmpeg -f s16le -ar 48000 -ac 2 -ss 0.857 -i out.pcm music.wav"""
import json, os, sys, urllib.request
from pathlib import Path
body = {'composition_plan': json.loads(Path(sys.argv[1]).read_text()), 'model_id': 'music_v2_5'}
if len(sys.argv) > 3: body['seed'] = int(sys.argv[3])
ask = urllib.request.Request('https://api.elevenlabs.io/v1/music?output_format=pcm_48000', method='POST', headers={'xi-api-key': os.environ['ELEVENLABS_API_KEY'], 'Content-Type': 'application/json'}, data=json.dumps(body).encode())
Path(sys.argv[2]).write_bytes(urllib.request.urlopen(ask, timeout=600).read())
