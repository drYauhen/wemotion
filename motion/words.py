"""Words and beats of the song as marks: any layer can come on one and leave at the end of it (motion/slides.py, `pin`).

    pin: {start: {word: Fine, line: "I said I'm fine", n: 2}, end: {word: Fine, line: "I said I'm fine", n: 2, edge: end}}
    pin: {start: {beat: 34}, end: {beat: 36}}

`word` as it is sung, capitals and commas do not matter. `line`: only in lines with these words; without it the whole song counts.
`n`: the n-th of them (1). `edge: end` = when the word is over, `edge: line` = when its line is over. `beat`: the n-th beat of the song.

The line is a part of the mark so that a tie never jumps to another word by itself: when the lyrics change and the line is gone, the
mark is gone, too, and the layer stays where it was. The app finds the marks in the same way (app/Sources/WeMotion/Words.swift).

The words are whatever `_song` of the scene has as `lines` with `words` and their `start_s`, `end_s`: where they come from does not matter here."""
import unicodedata

LONG = 3.0      # an aligner stretches the last word over the whole solo: nobody sings one longer than this


def plain(text):
    """Only letters and digits, small: `Go-go,` is `gogo`."""
    return "".join(c for c in unicodedata.normalize("NFC", str(text)).lower() if c.isalnum())


def said(song, word, line=None):
    """[(word, its line)]: every time it is sung, in the order of the song."""
    w, l = plain(word), None if line is None else plain(line)
    return [(x, L) for L in sorted((song or {}).get("lines") or [], key=lambda L: L.get("start_s") or 0.0) if l is None or plain(L.get("text", "")) == l
            for x in L.get("words") or [] if w and "start_s" in x and "end_s" in x and plain(x.get("text", "")) == w]


def _over(x): return min(x["end_s"], x["start_s"] + LONG)


def time(mark, scene):
    """When the word or the beat of a mark is, on the timeline of `scene`; None when it is not there."""
    n = int(mark.get("n", 1))
    if "beat" in mark:
        clock = scene.get("_clock"); beats = clock._grid()[0] if clock else []; n = int(mark["beat"])
        return beats[n - 1] + clock.offset if 1 <= n <= len(beats) else None
    hits = said(scene.get("_song"), mark["word"], mark.get("line"))
    if not 1 <= n <= len(hits): return None
    x, line = hits[n - 1]; edge = mark.get("edge")
    return x["start_s"] if edge not in ("end", "line") else _over(x) if edge == "end" else max(_over(w) for w in line["words"] if "start_s" in w and "end_s" in w)


def missing(mark, scene):
    """Why there is no such mark, for whoever set it."""
    clock, song = scene.get("_clock"), scene.get("_song")
    if "beat" in mark: return f"the song has no beat {mark['beat']}, it has {len(clock._grid()[0])}" if clock else "no song is heard here, so there are no beats"
    if not (song or {}).get("lines"): return "the song heard here has no words" if clock else "no song is heard here, so there are no words"
    here = said(song, mark["word"], mark.get("line")); every = said(song, mark["word"])
    where = " in the line “%s”" % mark["line"] if mark.get("line") else ""
    if here: return f"“{mark['word']}” is sung {len(here)} times{where}, there is no {mark.get('n', 1)}"
    if every: return f"“{mark['word']}” is not{where or ' in the song'}, but in: " + "; ".join(dict.fromkeys(f"“{L.get('text', '')}”" for _, L in every[:12]))
    return f"“{mark['word']}” is not in the song"


def listing(scene):
    """Every line with its seconds, for an agent that looks for a word."""
    return "\n".join(f"{L['start_s']:.2f}-{L['end_s']:.2f} [{L.get('section') or '?'}] {L.get('text', '')} | " + " ".join(f"{w['text']} {w['start_s']:.2f}" for w in L.get("words") or [] if "start_s" in w)
                     for L in sorted((scene.get("_song") or {}).get("lines") or [], key=lambda L: L.get("start_s") or 0.0) if L.get("start_s") is not None and L.get("end_s") is not None)
