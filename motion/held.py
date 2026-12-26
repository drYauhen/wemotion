"""A cut that is held: the paper around a figure in a clip stays as it is while the figure moves inside it, and is cut anew only when the
figure would leave it, like cutout animation shot by hand.

    - type: video
      outline: {mask: auto}
      edge: {kind: scissors, params: {rim: 40}, hold: true}      # or hold: 0.5, one cut stays at least that long, seconds

The clip is known as a whole, so a cut is made around all the places where the figure is while it lasts: nothing of it is ever cut off. It lasts
as long as the paper is nowhere more than twice as wide as the rim. So the rim says everything: a narrow one follows the figure closely
and changes often, a wide one is a rough easy outline that stays for long; it does not go round the fingers, and it closes the gaps it fills."""
import cv2
import numpy as np

LEAST = 0.125      # s, one cut stays at least this long, however fast the figure is
CRUMBS = 0.002     # of the figure: so little of it may lie out of reach, the finder trembles in the hair


def least(o):
    """How long a cut of the edge `o` stays at least, s; None: it is made for every frame."""
    v = o.get("hold") if isinstance(o, dict) else None
    return None if not v else LEAST if v is True else max(float(v), 0.0)


def plan(masks, room, fewest):
    """[(first, end)]: the stretches of frames that share one cut. masks: the figure in every frame, bool; room: px the paper may be wider than its rim, one
    number or one for every frame; fewest: frames of a stretch, only a jump of the picture makes it shorter."""
    out, first, n = [], 0, len(masks); room = np.broadcast_to(np.asarray(room, np.float32), n)
    every = far = None
    for i in range(n):
        m = masks[i]; d = _away(m)
        if every is not None:
            e, f = every | m, np.maximum(far, d); jump = 3 * (masks[i - 1] & m).sum() < (masks[i - 1] | m).sum()
            if not jump and (i - first < fewest or (f[e] > room[first]).sum() <= CRUMBS * max(m.sum(), 1)): every, far = e, f; continue
            out.append((first, i)); first = i
        every, far = m, d
    return out + [(first, n)] if n else []


def _away(m): return cv2.distanceTransform((~m).astype(np.uint8), cv2.DIST_L2, 5) if m.any() else np.zeros(m.shape, np.float32)


def around(masks, size, room):
    """The shape (L array of this size) of one cut: everywhere the figure is in its frames, without the notches a wide cut passes over."""
    w, h = size; m = cv2.resize(np.any(masks, 0).astype(np.uint8) * 255, (w, h), interpolation=cv2.INTER_LINEAR) > 127; p = int(np.ceil(room)) + 2
    if not m.any() or room < 1: return m.astype(np.uint8) * 255
    wide = (_away(np.pad(m, p)) <= room).astype(np.uint8); full = cv2.distanceTransform(wide, cv2.DIST_L2, 5)[p:-p, p:-p] > room
    return (full | m).astype(np.uint8) * 255
