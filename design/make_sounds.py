"""Makes the focus alarm sounds in Resources/Sounds. Needs numpy.

They are synthesised from scratch, so they carry no third-party licence. Each one is
three to four seconds long and as loud as a file can sensibly be, with most energy at 1 to
5 kHz, where hearing is sharpest and small laptop speakers still work, so it stands out from the short macOS system sounds other apps use.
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


def presence(s):
    """Lifts 2 to 5 kHz, where hearing is most sensitive and laptop speakers still work well."""
    spec = np.fft.rfft(s)
    f = np.fft.rfftfreq(len(s), 1 / RATE)
    spec *= 1 + 1.5 * np.exp(-((np.log2(np.maximum(f, 1) / 3200)) ** 2) / 0.6)
    spec[f < 150] = 0  # inaudible on small speakers, and it uses up headroom
    return np.fft.irfft(spec, len(s))


def level(s, amount):
    """Evens out loud and quiet moments, so the tail of a strike stays loud."""
    n = int(RATE * 0.03)
    env = np.sqrt(np.convolve(s ** 2, np.ones(n) / n, "same"))
    return s / (env + env.max() * 0.03) ** amount


def save(name, s, drive, even=0.5):
    s = level(presence(s), even)
    s = np.tanh(s / np.max(np.abs(s)) * drive)  # soft limiting makes it louder without clipping
    fade = int(RATE * 0.05)
    s[-fade:] *= np.linspace(1, 0, fade)
    s = s / np.max(np.abs(s)) * 0.9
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

    # A hand bell shaken hard without a break.
    strikes = [(i * 0.07, struck(1250 if i % 2 else 1480, 0.7, BELL, 6)) for i in range(42)]
    save("Alarm Bell", mix(3.4, *strikes), 3)

    # Four quick beeps, four times, like a bedside clock.
    beeps = [(r * 0.8 + i * 0.13, tone(2300, 0.1)) for r in range(4) for i in range(4)]
    save("Digital Alarm", mix(3.2, *beeps), 3, even=0)

    # Bright notes climbing a major chord, three times.
    climb = [(r * 1.05 + i * 0.12, struck(f, 1.2, BELL, 3)) for r in range(3) for i, f in enumerate((988, 1245, 1480, 1976))]
    save("Rising Chime", mix(3.8, *climb), 3)

    # A wooden tune, twice.
    notes = [(0, 1047), (0.14, 1319), (0.28, 1568), (0.42, 1319), (0.56, 2093), (0.7, 1568), (0.84, 2093)]
    tune = [(r * 1.4 + a, struck(f, 0.8, WOOD, 5)) for r in range(2) for a, f in notes]
    save("Marimba", mix(3.2, *tune), 3.5)

    # Three deep strikes.
    save("Big Gong", mix(4.0, *[(i * 0.9, struck(440, 2.6, GONG, 1.2)) for i in range(3)]), 3.5)

    # A two-tone siren.
    t = np.arange(int(RATE * 3.2)) / RATE
    freq = 1500 + 600 * np.sin(2 * np.pi * t / 0.8 - np.pi / 2)
    phase = 2 * np.pi * np.cumsum(freq) / RATE
    save("Siren", (np.sin(phase) + 0.35 * np.sin(2 * phase) + 0.2 * np.sin(3 * phase)) * np.minimum(1, t / 0.02), 2.5, even=0)

    # Three blasts of a stadium horn: slightly detuned reeds.
    horn = sum(tone(f, 0.75, [1 / (k + 1) ** 0.6 for k in range(10)]) for f in (466, 470, 587, 592))
    last = sum(tone(f, 1.5, [1 / (k + 1) ** 0.6 for k in range(10)]) for f in (466, 470, 587, 592))
    save("Air Horn", mix(3.4, (0, horn), (0.9, horn), (1.8, last)), 3, even=0)

    # Two alternating tones, as in a building evacuation alarm.
    pairs = [(i * 0.25, tone(2600 if i % 2 else 1950, 0.245)) for i in range(14)]
    save("Emergency", mix(3.5, *pairs), 3, even=0)


if __name__ == "__main__":
    main()
