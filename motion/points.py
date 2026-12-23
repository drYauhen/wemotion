"""Named points on a figure: a hand, a heel, a microphone. An effect starts there or turns around it (a setting with `points: true`).

    points:
      mouth: [0.42, 0.31]                                  # the same for the whole picture or clip
      hand:                                                # its own place in every pose
        - {pose: 1.26, at: [0.52, 0.20]}                   # a pose of a video: its moment in the clip
        - {pose: [0.0124, 0.0262, 0.1795, 0.9507], at: [0.08, 0.11]}     # a pose of a picture: its window from `figures`

A place is a pair of fractions of the whole file, so another width, crop or order of poses does not shift it. A pose without
its own place takes that of the nearest pose of the clip, or the same spot from the middle of the feet of the first one in a picture.
In a clip that simply plays the poses are moments of its way (`along`); motion/faces.py finds mouths and their ways.
`left`, `right`, `top`, `bottom` and `middle` are there by themselves, on every figure and on every word: the sides of what is seen.

`inside()` gives a point in the pixels of the figure's picture. With the matrix of the figure at any time (Look.placed in
motion/lights.py) that is a place on the canvas which moves, turns and grows with the figure: all that a layer attached to it needs."""
SIDES = {"left": (0.0, 0.5), "right": (1.0, 0.5), "top": (0.5, 0.0), "bottom": (0.5, 1.0), "middle": (0.5, 0.5)}


def _pair(v): return (float(v[0]), float(v[1])) if isinstance(v, (list, tuple)) and len(v) == 2 and all(isinstance(x, (int, float)) for x in v) else None


def _same(a, b):
    a, b = (x if isinstance(x, (list, tuple)) else [x] for x in (a, b))
    return len(a) == len(b) and all(isinstance(x, (int, float)) and abs(x - y) < 0.002 for x, y in zip(a, b))


def _feet(w): return w[0] + w[2] / 2, w[1] + w[3]


def place(value, pose=None):
    """Where a point is in a pose (its moment, its window, None = no poses), in fractions of the whole file, or None."""
    one = _pair(value); window = isinstance(pose, (list, tuple))
    if one and not window: return one
    marks = [(m.get("pose"), at) for m in value if isinstance(m, dict) and (at := _pair(m.get("at")))] if isinstance(value, (list, tuple)) and not one else []
    if pose is not None:
        for p, at in marks:
            if _same(p, pose): return at
    if window:
        if one: return one if pose[0] <= one[0] <= pose[0] + pose[2] and pose[1] <= one[1] <= pose[1] + pose[3] else None
        for p, at in marks:
            if isinstance(p, (list, tuple)) and len(p) == 4: a, b = _feet(p), _feet(pose); return at[0] - a[0] + b[0], at[1] - a[1] + b[1]
        return None
    marks = [m for m in marks if not isinstance(m[0], (list, tuple))] or marks
    if not marks: return None
    return min(marks, key=lambda m: abs(m[0] - pose))[1] if isinstance(pose, (int, float)) and all(isinstance(m[0], (int, float)) for m in marks) else marks[0][1]


def along(value, moment):
    """Where a point is at a moment (s) of a clip that plays: between two of its places it goes straight from one to the other."""
    one = _pair(value)
    if one: return one
    marks = sorted((float(m["pose"]), at) for m in value or [] if isinstance(m, dict) and isinstance(m.get("pose"), (int, float)) and (at := _pair(m.get("at")))) if isinstance(value, (list, tuple)) else []
    if not marks: return None
    for (a, p), (b, q) in zip(marks, marks[1:]):
        if a <= moment < b: k = (moment - a) / (b - a); return p[0] + (q[0] - p[0]) * k, p[1] + (q[1] - p[1]) * k
    return marks[0][1] if moment < marks[0][0] else marks[-1][1]


def seen(sprite):
    """What is seen of a picture, in its pixels."""
    img = sprite.img; kept = sprite.__dict__.get("_seen")
    if not kept or kept[0] is not img: kept = sprite.__dict__["_seen"] = (img, img.getchannel("A").getbbox() or (0, 0, *img.size))
    return kept[1]


def inside(layer, sprite, name, pose=None, box=None):
    """The point in the pixels of a figure's picture; None = this figure has no such point,
    False = the picture is in pieces and another one has it. pose: its number in the layer's list.
    box: what to take the sides of instead of what is seen now."""
    own = (layer.spec.get("points") or {}).get(name)
    if own is None:
        if name not in SIDES: return None
        x0, y0, x1, y1 = box or seen(sprite); fx, fy = SIDES[name]; return x0 + fx * (x1 - x0), y0 + fy * (y1 - y0)
    if not layer.frame and len(layer.units) != 1: return None
    mine = layer.pose_list(); at = place(own, mine[pose] if mine and pose is not None else None)
    if at is None: return None
    x, y, w, h = layer.part(pose); ox, oy = sprite.pos[0] - sprite.pivot[0], sprite.pos[1] - sprite.pivot[1]
    fx, fy, fw, fh = layer.frame or (ox, oy, *sprite.pixels()[1])
    p = fx - ox + (at[0] - x) / w * fw, fy - oy + (at[1] - y) / h * fh
    return p if len(layer.units) == 1 or 0 <= p[0] < sprite.img.width and 0 <= p[1] < sprite.img.height else False


def pictures(layer, folder, height):
    """For the app: a picture of every pose to mark points on, [{pose, path, box: the part of the file it shows}]."""
    import os
    from PIL import Image
    os.makedirs(folder, exist_ok=True); out = []; mine = layer.pose_list(); src = layer.source
    for i in range(max(len(mine), 1)):
        sp = layer.pose_picture(i) if mine else layer.units[0].sprite
        ox, oy = sp.pos[0] - sp.pivot[0], sp.pos[1] - sp.pivot[1]; x, y, w, h = layer.frame or (ox, oy, *sp.img.size)
        im = sp.img.crop((round(x - ox), round(y - oy), round(x - ox + w), round(y - oy + h)))
        k = height / im.height; im = im.resize((max(1, round(im.width * k)), height), Image.LANCZOS)
        p = os.path.join(folder, f"{i}.png"); im.save(p)
        pose = mine[i] if mine else None
        out.append({"pose": list(pose) if isinstance(pose, (list, tuple)) else pose, "path": p, "box": list(layer.part(i if mine else None))})
    return out
