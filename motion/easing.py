"""Функции сглаживания (easing). t в диапазоне 0..1 -> 0..1 (может выходить за 1 у back/elastic)."""
import math

def linear(t): return t
def in_quad(t): return t * t
def out_quad(t): return 1 - (1 - t) ** 2
def in_out_quad(t): return 2 * t * t if t < .5 else 1 - (-2 * t + 2) ** 2 / 2
def in_cubic(t): return t ** 3
def out_cubic(t): return 1 - (1 - t) ** 3
def in_out_cubic(t): return 4 * t ** 3 if t < .5 else 1 - (-2 * t + 2) ** 3 / 2
def out_expo(t): return 1 if t >= 1 else 1 - 2 ** (-10 * t)

def out_back(t, s=1.70158):
    t -= 1
    return t * t * ((s + 1) * t + s) + 1

def in_back(t, s=1.70158):
    return t * t * ((s + 1) * t - s)

def out_elastic(t):
    if t in (0, 1): return t
    return 2 ** (-10 * t) * math.sin((t * 10 - .75) * (2 * math.pi) / 3) + 1

def out_bounce(t):
    n, d = 7.5625, 2.75
    if t < 1 / d: return n * t * t
    if t < 2 / d: t -= 1.5 / d; return n * t * t + .75
    if t < 2.5 / d: t -= 2.25 / d; return n * t * t + .9375
    t -= 2.625 / d; return n * t * t + .984375

EASINGS = {
    "linear": linear, "inQuad": in_quad, "outQuad": out_quad, "inOutQuad": in_out_quad,
    "inCubic": in_cubic, "outCubic": out_cubic, "inOutCubic": in_out_cubic, "outExpo": out_expo,
    "outBack": out_back, "inBack": in_back, "outElastic": out_elastic, "outBounce": out_bounce,
}

def get(name):
    if callable(name): return name
    if name not in EASINGS:
        raise ValueError(f"Неизвестный easing '{name}'. Доступны: {', '.join(EASINGS)}")
    return EASINGS[name]
