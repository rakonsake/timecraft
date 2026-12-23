"""Makes the focus alarm sounds in Resources/Sounds. Needs numpy.

They are synthesised from scratch, so they carry no third-party licence. Each one is
two to three seconds long and built around 0.6 to 3 kHz, where small laptop speakers are
loudest, so it stands out from the short macOS system sounds other apps use.
"""
import os
import wave

import numpy as np

RATE = 32000
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Resources", "Sounds")


def struck(freq, length, partials, decay):
    """A struck object: partials are (frequency ratio, level, decay multiplier)."""
    t = np.arange(int(RATE * length)) / RATE
    s = sum(a * np.sin(2 * np.pi * freq * r * t) * np.exp(-t * decay * d) for r, a, d in partials)
    return s * np.minimum(1, t / 0.002)


def tone(freq, length, harmonics=(1, 0.35, 0.25, 0.1)):
    """A steady electronic beep with short fades so it does not click."""
    t = np.arange(int(RATE * length)) / RATE
    s = sum(a * np.sin(2 * np.pi * freq * (i + 1) * t) for i, a in enumerate(harmonics))
    return s * np.clip(np.minimum(t, length - t) / 0.005, 0, 1)


def mix(length, *parts):
    out = np.zeros(int(RATE * length))
    for start, s in parts:
        i = int(RATE * start)
        n = min(len(s), len(out) - i)
        out[i:i + n] += s[:n]
    return out


def save(name, s, drive, peak=0.92):
    s = np.tanh(s / np.max(np.abs(s)) * drive)  # soft limiting makes it louder without clipping
    fade = int(RATE * 0.05)
    s[-fade:] *= np.linspace(1, 0, fade)
    s = s / np.max(np.abs(s)) * peak
    with wave.open(os.path.join(OUT, name + ".wav"), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes((s * 32767).astype("<i2").tobytes())


BELL = [(1, 1, 1), (2.0, 0.6, 1.4), (2.76, 0.5, 1.8), (5.4, 0.25, 3)]
WOOD = [(1, 1, 1), (3.93, 0.35, 3), (9.2, 0.08, 6)]
GONG = [(1, 1, 1), (1.48, 0.7, 1.2), (2.09, 0.8, 1.5), (2.94, 0.6, 2), (4.1, 0.35, 3)]


def main():
    os.makedirs(OUT, exist_ok=True)

    # A hand bell shaken quickly, twice.
    strikes = [(r + i * 0.075, struck(1050 if i % 2 else 1250, 0.7, BELL, 7)) for r in (0, 1.15) for i in range(10)]
    save("Alarm Bell", mix(2.6, *strikes), 2.2)

    # Four quick beeps, twice, like a bedside clock.
    beeps = [(r + i * 0.14, tone(2050, 0.085)) for r in (0, 1.0) for i in range(4)]
    save("Digital Alarm", mix(2.0, *beeps), 1.6, peak=0.7)

    # Bright notes climbing a major chord.
    climb = [(r + i * 0.13, struck(f, 1.2, BELL, 4)) for r in (0, 1.2) for i, f in enumerate((784, 988, 1175, 1568))]
    save("Rising Chime", mix(3.0, *climb), 2.0)

    # A wooden tune.
    tune = [(0, 784), (0.15, 1047), (0.3, 1319), (0.45, 1047), (0.6, 1568), (1.05, 784), (1.2, 1047), (1.35, 1319), (1.5, 1047), (1.65, 1568)]
    save("Marimba", mix(2.4, *[(a, struck(f, 0.7, WOOD, 7)) for a, f in tune]), 2.4)

    # One deep strike with a long ring.
    save("Big Gong", mix(3.4, (0, struck(330, 3.4, GONG, 1.1))), 2.6)

    # A two-tone siren.
    t = np.arange(int(RATE * 2.4)) / RATE
    freq = 1000 + 350 * np.sin(2 * np.pi * t / 0.8 - np.pi / 2)
    phase = 2 * np.pi * np.cumsum(freq) / RATE
    save("Siren", (np.sin(phase) + 0.35 * np.sin(2 * phase) + 0.2 * np.sin(3 * phase)) * np.minimum(1, t / 0.02), 1.6, peak=0.6)


if __name__ == "__main__":
    main()
