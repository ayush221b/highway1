"""Read Poly Haven Radiance panoramas and measure their brightest sky patch."""
from pathlib import Path

import numpy as np
from PIL import Image


def rgbe(path):
    with path.open('rb') as f:
        while f.readline().strip():
            pass
        y, height, x, width = f.readline().split()
        assert y == b'-Y' and x == b'+X'
        w, h = int(width), int(height)
        data = f.read()
    pixels = np.empty((h, 4, w), 'u1')
    i = 0
    for row in pixels:
        assert data[i:i + 4] == b'\x02\x02' + w.to_bytes(2, 'big')
        i += 4
        for channel in row:
            j = 0
            while j < w:
                n = data[i]
                i += 1
                assert n
                if n > 128:
                    n -= 128
                    channel[j:j+n] = data[i]
                    i += 1
                else:
                    channel[j:j+n] = np.frombuffer(data, 'u1', n, i)
                    i += n
                j += n
            assert j == w
    rgb = pixels.transpose(0, 2, 1).astype('f')
    return np.ldexp(rgb[:, :, :3], rgb[:, :, 3:].astype('i') - 136)


def measure(rgb):
    h, w, _ = rgb.shape
    sky = rgb[:h // 2]
    luminance = sky @ np.array([.2126, .7152, .0722], 'f')
    y, x = np.unravel_index(luminance.argmax(), luminance.shape)
    return ((x + .5) / w - .5) * 360, 90 - (y + .5) / h * 180, luminance[y, x], np.median(luminance)


# Keys map to the original filenames. Moonrise is opposite the sun.
PHOTOS = {
    'moon': 'qwantani_moonrise',
    'dusk': 'qwantani_dusk_2',
    'dawn': 'belfast_sunset',
    'early': 'kloppenheim_06',
    'morning': 'qwantani_morning',
    'noon': 'qwantani_afternoon',
    'afternoon': 'kloofendal_48d_partly_cloudy',
    'gold': 'qwantani_sunset',
    'sunset': 'syferfontein_1d_clear',
    'overcast': 'kloofendal_overcast',
    'mist': 'kloofendal_misty_morning',
}


def radiance(path, rgb):
    """Radiance RGBE, literal packets. Only the small reflection map needs it."""
    h, w, _ = rgb.shape
    exponent = np.frexp(rgb.max(axis=2))[1]
    mantissa = np.ldexp(rgb, 8 - exponent[:, :, None])
    pixels = np.dstack((mantissa, exponent + 128)).astype('u1')
    with path.open('wb') as f:
        f.write(f'#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y {h} +X {w}\n'.encode())
        for row in pixels:
            f.write(b'\x02\x02' + w.to_bytes(2, 'big'))
            for channel in row.T:
                for x in range(0, w, 128):
                    part = channel[x:x+128]
                    f.write(bytes([part.size]) + part.tobytes())


def prepare(rgb, name, output):
    a, e, peak, median = measure(rgb)
    h, w, _ = rgb.shape
    assert (w, h) == (2048, 1024)
    # Bake longitude into both textures. The two environments share a transform.
    x = round((.5 + a / 360) * w - .5)
    rgb = np.roll(rgb, (0 if name == 'moon' else w // 2) - x, axis=1)
    # Normalize diffuse light. Soft-limit the aureole, preserving its hue.
    # Remove the solar core (and lens spikes) before filtering reflections.
    rgb *= .32 / median
    if peak > 100:
        y, x = np.ogrid[:h, :w]
        dx = abs(x - (0 if name == 'moon' else w // 2))
        radius = np.hypot(np.minimum(dx, w - dx) * np.cos(np.radians(e)),
                          y - (90 - e) * h / 180)
        size = 34 if name == 'noon' else 16
        ring = np.median(rgb[(radius > size) & (radius < size+4)], axis=0)
        weight = np.clip((radius - size * .5) / (size * .5), 0, 1)[:, :, None]
        rgb = rgb * weight + ring * (1-weight)
    bright = np.maximum(0, rgb.max(axis=2, keepdims=True) - .75)
    rgb *= (.75 + bright / (1 + bright / 3)) / (.75 + bright)
    # Store the hemisphere at full resolution plus 5.6 degrees below horizon.
    # Log encoding retains highlight range in a browser-decoded data texture.
    photo = np.log2(1 + 8*rgb[:544]) / 5
    Image.fromarray(np.rint(255*photo).astype('u1')).save(output / f'{name}.png')
    # Below the horizon, fade to soft ground bounce instead of mirrored sky.
    ground = np.clip((np.arange(h, dtype='f') - h//2) / 75, 0, 1)[:, None, None]
    rgb = rgb*(1-ground) + ground*np.array([.12, .115, .11], 'f')
    light = rgb.reshape(128, 8, 256, 8, 3).mean((1, 3))
    radiance(output / f'{name}.hdr', light)


if __name__ == '__main__':
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('originals', type=Path, help='directory of original 2k HDRs')
    parser.add_argument('--output', type=Path, default=Path('assets/world/sky'))
    args = parser.parse_args()
    args.output.mkdir(exist_ok=True, parents=True)
    for name, source in [*PHOTOS.items(), (None, 'rosendal_mountain_midmorning')]:
        path = args.originals / (source + ('_puresky' if name else '') + '.hdr')
        rgb = rgbe(path)
        a, e, peak, median = measure(rgb)
        print(f'{source:40} {a:6.2f} {e:6.2f} {peak:10.3f} {median:7.3f}')
        if name:
            prepare(rgb, name, args.output)
