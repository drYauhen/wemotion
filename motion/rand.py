"""Seeded randomness keyed by what it is for.

rng(seed, "L12.W3", "tilt") always gives the same generator for the same keys, whatever else is in the scene,
so editing one word never reshuffles the random tilts or delays of the others (unlike one generator drawn in order).
"""
import hashlib, random


def rng(seed, *keys):
    if isinstance(seed, float) and seed.is_integer(): seed = int(seed)   # 7.0 from a JSON editor == 7
    h = hashlib.sha256(repr((seed,) + tuple(keys)).encode("utf-8")).digest()
    return random.Random(int.from_bytes(h[:8], "big"))


def uniform(seed, a, b, *keys):
    """One number in [a, b] for these keys."""
    return rng(seed, *keys).uniform(a, b)
