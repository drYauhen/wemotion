"""Easing functions: t in 0..1 -> 0..1 (back/elastic/spring may overshoot).

The full Robert Penner set (in/out/inOut for sine, quad, cubic, quart, quint, expo, circ, back, elastic,
bounce), using the formulas published at easings.net, plus a physical spring. Names follow the
camelCase convention used by anime.js/GSAP-style tools: outBack, inOutCubic, ..."""
import math

C1 = 1.70158
C2 = C1 * 1.525
C3 = C1 + 1
C4 = 2 * math.pi / 3
C5 = 2 * math.pi / 4.5


def linear(t): return t

def in_sine(t): return 1 - math.cos(t * math.pi / 2)
def out_sine(t): return math.sin(t * math.pi / 2)
def in_out_sine(t): return -(math.cos(math.pi * t) - 1) / 2

def _power(n):
    def i(t): return t ** n
    def o(t): return 1 - (1 - t) ** n
    def io(t): return 2 ** (n - 1) * t ** n if t < .5 else 1 - (-2 * t + 2) ** n / 2
    return i, o, io

in_quad, out_quad, in_out_quad = _power(2)
in_cubic, out_cubic, in_out_cubic = _power(3)
in_quart, out_quart, in_out_quart = _power(4)
in_quint, out_quint, in_out_quint = _power(5)

def in_expo(t): return 0 if t <= 0 else 2 ** (10 * t - 10)
def out_expo(t): return 1 if t >= 1 else 1 - 2 ** (-10 * t)
def in_out_expo(t):
    if t <= 0 or t >= 1: return min(max(t, 0), 1)
    return 2 ** (20 * t - 10) / 2 if t < .5 else (2 - 2 ** (-20 * t + 10)) / 2

def in_circ(t): return 1 - math.sqrt(1 - min(t, 1) ** 2)
def out_circ(t): return math.sqrt(1 - (min(t, 1) - 1) ** 2)
def in_out_circ(t):
    return (1 - math.sqrt(1 - (2 * t) ** 2)) / 2 if t < .5 else (math.sqrt(1 - (-2 * t + 2) ** 2) + 1) / 2

def in_back(t): return C3 * t ** 3 - C1 * t ** 2
def out_back(t): return 1 + C3 * (t - 1) ** 3 + C1 * (t - 1) ** 2
def in_out_back(t):
    if t < .5: return (2 * t) ** 2 * ((C2 + 1) * 2 * t - C2) / 2
    return ((2 * t - 2) ** 2 * ((C2 + 1) * (t * 2 - 2) + C2) + 2) / 2

def in_elastic(t):
    if t <= 0 or t >= 1: return min(max(t, 0), 1)
    return -2 ** (10 * t - 10) * math.sin((t * 10 - 10.75) * C4)
def out_elastic(t):
    if t <= 0 or t >= 1: return min(max(t, 0), 1)
    return 2 ** (-10 * t) * math.sin((t * 10 - .75) * C4) + 1
def in_out_elastic(t):
    if t <= 0 or t >= 1: return min(max(t, 0), 1)
    if t < .5: return -(2 ** (20 * t - 10) * math.sin((20 * t - 11.125) * C5)) / 2
    return 2 ** (-20 * t + 10) * math.sin((20 * t - 11.125) * C5) / 2 + 1

def out_bounce(t):
    n, d = 7.5625, 2.75
    if t < 1 / d: return n * t * t
    if t < 2 / d: t -= 1.5 / d; return n * t * t + .75
    if t < 2.5 / d: t -= 2.25 / d; return n * t * t + .9375
    t -= 2.625 / d; return n * t * t + .984375
def in_bounce(t): return 1 - out_bounce(1 - t)
def in_out_bounce(t): return (1 - out_bounce(1 - 2 * t)) / 2 if t < .5 else (1 + out_bounce(2 * t - 1)) / 2


def spring_curve(t, bounces=2.0, decay=5.3):
    """Damped spring from 0 to 1 that has settled (within ~0.5%) by t=1.
    bounces: about how many overshoots are visible; decay: higher settles sooner and overshoots less."""
    if t <= 0: return 0.0
    if t >= 1: return 1.0
    w = 2 * math.pi * max(bounces, 0.25)
    return 1 - math.exp(-decay * t) * math.cos(w * t)


def spring(t): return spring_curve(t)


EASINGS = {
    "linear": linear,
    "inSine": in_sine, "outSine": out_sine, "inOutSine": in_out_sine,
    "inQuad": in_quad, "outQuad": out_quad, "inOutQuad": in_out_quad,
    "inCubic": in_cubic, "outCubic": out_cubic, "inOutCubic": in_out_cubic,
    "inQuart": in_quart, "outQuart": out_quart, "inOutQuart": in_out_quart,
    "inQuint": in_quint, "outQuint": out_quint, "inOutQuint": in_out_quint,
    "inExpo": in_expo, "outExpo": out_expo, "inOutExpo": in_out_expo,
    "inCirc": in_circ, "outCirc": out_circ, "inOutCirc": in_out_circ,
    "inBack": in_back, "outBack": out_back, "inOutBack": in_out_back,
    "inElastic": in_elastic, "outElastic": out_elastic, "inOutElastic": in_out_elastic,
    "inBounce": in_bounce, "outBounce": out_bounce, "inOutBounce": in_out_bounce,
    "spring": spring,
}


def get(name):
    if callable(name): return name
    if name not in EASINGS:
        raise ValueError(f"Unknown easing '{name}'. Available: {', '.join(EASINGS)}")
    return EASINGS[name]
