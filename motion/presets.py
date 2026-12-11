"""Библиотека анимационных пресетов.

Пресет входа — функция (p, params) -> dict трансформации, где p идёт 0..1 (уже с easing).
При p=1 юнит должен быть в "покое" (нулевая трансформация).
Пресет выхода по умолчанию — тот же пресет, проигранный в обратную сторону.
Idle-пресет — функция (t_seconds, index, params) -> dict, крутится пока юнит на экране.

Чтобы добавить свой пресет, достаточно декоратора @enter("имя") или @idle("имя").
"""
import math

ENTER, IDLE = {}, {}
# easing и опорная точка (pivot) по умолчанию для пресета
DEFAULTS = {}

def enter(name, easing="outCubic", pivot="center"):
    def deco(fn):
        ENTER[name] = fn; DEFAULTS[name] = {"easing": easing, "pivot": pivot}; return fn
    return deco

def idle(name):
    def deco(fn): IDLE[name] = fn; return fn
    return deco

DIRS = {"left": (-1, 0), "right": (1, 0), "up": (0, -1), "down": (0, 1)}

@enter("fade")
def fade(p, k): return {"opacity": p}

@enter("slide", easing="outExpo")
def slide(p, k):
    dx, dy = DIRS[k.get("from", "left")]; d = k.get("distance", 300)
    return {"x": dx * d * (1 - p), "y": dy * d * (1 - p), "opacity": min(1, p * 2)}

@enter("pop", easing="outBack")
def pop(p, k):
    s = k.get("from_scale", 0.0) + (1 - k.get("from_scale", 0.0)) * p
    return {"sx": s, "sy": s, "opacity": min(1, p * 3)}

@enter("blur_in", easing="outCubic")
def blur_in(p, k):
    s = 1 + k.get("scale", 0.3) * (1 - p)
    return {"blur": k.get("radius", 18) * (1 - p), "opacity": p, "sx": s, "sy": s}

@enter("spin", easing="outBack")
def spin(p, k):
    return {"rot": k.get("angle", -180) * (1 - p), "sx": p, "sy": p, "opacity": min(1, p * 2)}

@enter("typewriter", easing="linear")
def typewriter(p, k): return {"opacity": 1.0 if p > 0 else 0.0}

@enter("wipe", easing="inOutCubic", pivot="left")
def wipe(p, k): return {"sx": max(p, 0.0001)}

@enter("drop", easing="linear", pivot="bottom")
def drop(p, k):
    """«Плюх»: падение сверху с ускорением, удар, сплющивание и пружинистое затухание."""
    h = k.get("height", 500); fall = k.get("fall", 0.45); squash = k.get("squash", 0.45)
    if p < fall:
        q = p / fall
        stretch = 1 + 0.25 * q  # вытягивается при падении
        return {"y": -h * (1 - q * q), "sy": stretch, "sx": 1 / stretch, "opacity": min(1, q * 4)}
    q = (p - fall) / (1 - fall)
    # затухающая пружина вокруг 1: в момент удара sy = 1 - squash
    osc = math.exp(-5 * q) * math.cos(q * math.pi * 3.5)
    sy = 1 - squash * osc
    return {"sy": sy, "sx": 1 / max(sy, 0.2)}

@enter("rise", easing="outBack")
def rise(p, k):
    d = k.get("distance", 120)
    return {"y": d * (1 - p), "opacity": min(1, p * 2), "rot": k.get("tilt", 12) * (1 - p)}

@idle("wave")
def wave(t, i, k):
    return {"y": math.sin(t * k.get("speed", 4) + i * k.get("phase", 0.5)) * k.get("amp", 12)}

@idle("float")
def float_(t, i, k):
    return {"y": math.sin(t * k.get("speed", 2)) * k.get("amp", 8),
            "rot": math.sin(t * k.get("speed", 2) * 0.7) * k.get("tilt", 2)}

@idle("pulse")
def pulse(t, i, k):
    s = 1 + math.sin(t * k.get("speed", 5) + i * k.get("phase", 0.0)) * k.get("amp", 0.04)
    return {"sx": s, "sy": s}

@idle("shake")
def shake(t, i, k):
    a = k.get("amp", 4)
    return {"x": math.sin(t * 53 + i * 7) * a, "y": math.cos(t * 47 + i * 3) * a,
            "rot": math.sin(t * 41 + i) * k.get("tilt", 2)}
