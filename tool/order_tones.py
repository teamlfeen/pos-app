"""نغمات منبّه الطلب الجديد (TAS-3945) بتعريف المتصفح نفسه (resources/js/order-alarm.js في الموقع): python3 tool/order_tones.py"""
import math, struct, wave, os

TONES = {
    'pager': ('square', 0.1, [(2400, 0, 0.08), (2400, 0.13, 0.08), (2400, 0.26, 0.08), (2400, 0.62, 0.08), (2400, 0.75, 0.08), (2400, 0.88, 0.08)]),
    'message': ('sine', 0.35, [(1046, 0, 0.16), (1568, 0.16, 0.4), (1046, 0.8, 0.16), (1568, 0.96, 0.4)]),
    'bell': ('triangle', 0.4, [(1318, 0, 0.7), (988, 0.35, 1.1)]),
}
RATE = 22050


def osc(kind, phase):
    p = phase % 1.0
    if kind == 'sine':
        return math.sin(2 * math.pi * p)
    if kind == 'square':
        return 1.0 if p < 0.5 else -1.0
    return 4 * abs(p - 0.5) - 1  # triangle


def render(kind, gain, notes):
    end = max(t + d for _, t, d in notes) + 0.05
    buf = [0.0] * int(end * RATE)
    for f, t, d in notes:
        start = int(t * RATE)
        for i in range(int((d + 0.02) * RATE)):
            s = i / RATE
            # ارتفاع أسي في 10 ms ثم خفوت أسي حتى نهاية النغمة، كما في Web Audio
            env = gain * (s / 0.01) if s < 0.01 else gain * math.exp(math.log(0.0001 / gain) * min(1.0, (s - 0.01) / max(d - 0.01, 0.001)))
            if start + i < len(buf):
                buf[start + i] += env * osc(kind, f * s)
    peak = max(1e-9, max(abs(x) for x in buf))
    scale = min(1.0, 0.9 / peak) * 32767
    return b''.join(struct.pack('<h', int(max(-1, min(1, x)) * scale)) for x in buf)


out = os.path.join(os.path.dirname(__file__), '..', 'assets', 'sounds')
for name, (kind, gain, notes) in TONES.items():
    with wave.open(os.path.join(out, f'order_{name}.wav'), 'wb') as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(RATE)
        w.writeframes(render(kind, gain, notes))
