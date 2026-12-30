"""The script of a project: what happens and who says what, in one place, read from top to bottom like a book.

    script:
      about: Two agents at a party. A stone has to leave the house before midnight.
      cast:
        Nova: {about: "the lead, flies, throws energy with her hands", color: "#C6453A"}
      scenes:
        - name: The bar
          lines:
            - {what: "Nova and Ada at the bar. A man with a glass comes closer."}
            - {id: d1, who: Nova, say: "Smile. He is looking."}
            - {id: d2, who: Ada, say: "I always smile."}

It is data of the project, like the words of its song: nothing of it is drawn by itself. A bubble or a text with `line: d1` takes its words
from the script, so a line is written, and corrected, only there. When it is said is the business of the layer that says it."""


SAYS = ("text", "bubble")      # layers that can have a line


def scenes(script): return [s for s in (script or {}).get("scenes") or [] if isinstance(s, dict)] if isinstance(script, dict) else []


def said(script):
    """Every line that somebody says, in order: [(scene, line)]."""
    return [(s, l) for s in scenes(script) for l in s.get("lines") or [] if isinstance(l, dict) and "say" in l]


def find(script, name): return next((l for _, l in said(script) if name is not None and str(l.get("id")) == str(name)), None)


def used(spec):
    """The ids of the lines that some text of the project says, linked copies looked into once."""
    out, todo = set(), [spec.get("layers") or [], *[(o or {}).get("layers") or [] for o in (spec.get("shared") or {}).values()]]
    while todo:
        for l in todo.pop():
            if not isinstance(l, dict) or l.get("off") is True: continue
            if l.get("line") is not None: out.add(str(l["line"]))
            if l.get("layers"): todo.append(l["layers"])
    return out


def waiting(spec):
    """The lines nobody says on the picture yet."""
    have = used(spec); return [l for _, l in said(spec.get("script")) if str(l.get("id")) not in have]


def words(layer, spec, warn=lambda m: None):
    """The words of a text or a bubble: its line of the script, else its own `text`."""
    if layer.get("line") is None: return str(layer.get("text") or "")
    l = find(spec.get("script"), layer["line"])
    if l is None: warn(f"The script has no line “{layer['line']}”"); return str(layer.get("text") or "")
    return str(l.get("say") or "")
