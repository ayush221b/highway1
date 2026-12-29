"""Measure the delivered AAC and the two stems left by score.py."""

import base64
import subprocess
from pathlib import Path

import numpy as np
from scipy import signal

from score import CUTS, LENGTH, OUT, SCRATCH, SR, filt

NAMES = (
    "Fog", "Lamps", "Wheel", "Pull away", "Deck",
    "19th Ave", "Row houses", "Tracks", "Tunnel",
    "Driver", "Headlands", "Farms", "Redwoods", "Wet wheel",
    "Pigeon Pt", "Plate", "Cliffs", "Dusk", "Bixby", "Title & menu",
)
PLOTS = Path(".work/score")


def db(x):
    return 20 * np.log10(np.maximum(x, 1e-9))


def rms(x):
    return np.sqrt(np.mean(x ** 2))


def span(a, b):
    return slice(round(a * SR), round(b * SR))


def measure(x, name):
    left, right = x.T
    width = db(rms(left - right) / rms(left + right))
    corr = np.corrcoef(left, right)[0, 1]
    print(f"{name:15}  {db(rms(x)):6.2f} dBFS   S/M {width:6.2f} dB   L/R {corr:5.2f}")


def attacks(x):
    # Find the strongest pick/beater edge within 40 ms either side of each
    # cut. Compare a 2 ms window with the preceding 8 ms at 0.5 ms steps.
    for at in CUTS:
        edge = filt(x[span(at - .06, at + .06)], 1400, "highpass")
        power = (edge ** 2).reshape(-1, 24, 2).mean(axis=(1, 2))
        change = np.convolve(power, np.r_[np.ones(4) / 4, -np.ones(16) / 16], "valid")
        i = np.argmax(change[24:185]) + 24
        print(f"{at:4.1f} s   edge {(i + 16 - 120) / 2:+5.1f} ms   {db(np.sqrt(change[i])):5.1f} dB")


def balance():
    melody, other = (filt(np.load(SCRATCH / f"{stem}.npy"), (330, 740), "bandpass", 6)
                     for stem in ("melody", "backing"))
    for a, b in [(22.0, 26.0), (49.5, 53.0)]:
        s = span(a, b)
        print(f"{a:g}–{b:g} s   theme/backing 330–740 Hz   {db(rms(melody[s]) / rms(other[s])):+.2f} dB")


def spectrum(x, width, height):
    # Log-spaced frequency rows, Hann-windowed spectra on both channels.
    freq, _, bins = signal.stft(x.T, SR, nperseg=4096, noverlap=4096 - len(x) // width)
    level = db(np.sqrt(np.mean(np.abs(bins[:, :, :width]) ** 2, axis=0)) * 2)
    rows = np.geomspace(16000, 35, height)
    power = np.array([np.interp(rows, freq, column) for column in level.T]).T
    stops = np.array([[6, 21, 31], [12, 65, 77], [22, 139, 143], [155, 206, 169], [255, 208, 78]])
    rgb = np.stack([np.interp(power, [-84, -66, -48, -30, -12], c) for c in stops.T], axis=2)
    png = subprocess.run(["ffmpeg", "-v", "error", "-f", "rawvideo", "-pix_fmt", "rgb24",
                          "-s", f"{width}x{height}", "-i", "-", "-f", "image2pipe", "-c:v", "png", "-"],
                         input=rgb.astype("uint8").tobytes(), capture_output=True, check=True, timeout=10)
    return base64.b64encode(png.stdout).decode()


def plot(x, sections, name):
    w, h = 1100, 150
    art = [f'<svg xmlns="http://www.w3.org/2000/svg" width="1240" height="{316*len(sections)+78}">',
           '<rect width="100%" height="100%" fill="#06151f"/>',
           '<g font-family="Arial, sans-serif" font-size="15" fill="#dbefee">']

    def label(px, py, text, style=""):
        art.append(f'<text x="{px}" y="{py}" {style}>{text}</text>')

    label(32, 38, "Opening", 'font-size="26" font-weight="bold"')
    label(238, 37, "RMS over 50 ms (dBFS)", 'fill="#ffd04e"')
    label(623, 37, "Spectrum (dBFS)")
    for i, color in enumerate(["#06151f", "#0c414d", "#168b8f", "#9bcea9", "#ffd04e"]):
        px = 772 + 83 * i
        art.append(f'<rect x="{px}" y="22" width="29" height="17" fill="{color}" stroke="#61848a"/>')
        label(px + 35, 37, f"−{84 - i * 18}")
    for i, (a, b, title) in enumerate(sections):
        y = 105 + i * 316
        label(32, y - 23, title, 'font-size="21" font-weight="bold"')
        src = x[span(a, b)]
        levels = db(np.sqrt(np.mean(src.reshape(-1, SR // 20, 2) ** 2, axis=(1, 2))))
        for v in (0, -24, -48, -72):
            label(88, y - v + 5, str(v), 'text-anchor="end"')
            art.append(f'<path stroke="#28424c" d="M100 {y - v}h{w}"/>')
        pts = " ".join(f"{100 + (j + .5) * w / len(levels):.1f},{y - max(v, -72):.1f}"
                       for j, v in enumerate(levels))
        art.append(f'<polyline fill="none" stroke="#ffd04e" stroke-width="2.3" points="{pts}"/>')
        y += 85
        data = spectrum(src, w, h)
        art.append(f'<image x="100" y="{y}" width="{w}" height="{h}" href="data:image/png;base64,{data}"/>')
        for f, text in [(16000, "16 kHz"), (4000, "4 kHz"), (1000, "1 kHz"), (250, "250 Hz"), (50, "50 Hz")]:
            label(88, round(y + 5 + h * np.log(16000 / f) / np.log(16000 / 35)),
                  text, 'text-anchor="end"')
        for j in range(0, int((b - a) * 2 + 1), 2 if b - a == 12 else 1):
            px = round(100 + j * .5 * w / (b - a))
            label(px, y + h + 25, f"{a + j * .5:g}", 'text-anchor="middle"')
            art.append(f'<path stroke="#65828a" d="M{px} {y + h}v6"/>')
        label(1222, y + h + 25, "s")
    art.append("</g></svg>")
    (PLOTS / f"{name}.svg").write_text("\n".join(art) + "\n")


def main():
    command = ["ffmpeg", "-nostats", "-i", str(OUT)]
    result = subprocess.run(command + ["-af", "ebur128=peak=true:framelog=verbose", "-f", "null", "-"],
                            capture_output=True, check=True, timeout=30)
    print(result.stderr.decode().split("Summary:")[-1])
    decoded = subprocess.check_output(command + ["-f", "f32le", "-"], stderr=subprocess.DEVNULL, timeout=30)
    x = np.frombuffer(decoded, "<f4").reshape(-1, 2)[:LENGTH]
    print(OUT.stat().st_size, "bytes,", len(x), "frames")
    print("DC", x.mean(axis=0, dtype=float), "max step", np.abs(np.diff(x, axis=0)).max())
    for a, b in [(0, .01), (48.0, 49.0), (49.15, 49.48), (62.9, 63)]:
        region = x[span(a, b)]
        print(f"{a:g}–{b:g} s RMS {db(rms(region)):.2f} dBFS   peak {db(abs(region).max()):.2f} dBFS")
    measure(x, "Total")
    sections = list(zip((0, *CUTS), (*CUTS, 63), NAMES))
    for a, b, name in sections:
        measure(x[span(a, b)], name)
        window = x[span(a, b)].reshape(-1, SR // 10, 2)
        loudest = db(np.sqrt(np.mean(window ** 2, axis=(1, 2))))
        print(f"   100 ms RMS max {loudest.max():.2f} dBFS at {a + loudest.argmax() / 10:.1f} s")
    attacks(x)
    balance()
    PLOTS.mkdir(exist_ok=True, parents=True)
    plot(x, sections[:6], "coast")
    plot(x, sections[-5:], "crossing")


if __name__ == "__main__":
    main()
