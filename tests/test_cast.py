"""Rules that give words their roles (motion/lyrics.py). Run: .venv/bin/python tests/test_cast.py"""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from motion import lyrics
from test_words import SONG       # I don't cry, I fly! (verse) | I fly so high! | Too high to cry, too free to lie (chorus)

def rule(word, role, why="set by hand", **k): return {"match": [word], "role": role, "why": why, **k}
def roles(s): return {w["id"]: w["role"] for l in lyrics.cast_table(s, SONG)["lines"] for w in l["words"]}
def pick(cast, word, role, **s): return lyrics.set_rule({**s, "cast": cast}, SONG, rule(word, role))


def test_one_rule_for_the_same_words():
    a = pick([], "i", "hero"); assert a == [rule("i", "hero")]
    b = pick(a + [rule("fly", "name")], "i", "shout"); assert b == [rule("fly", "name"), rule("i", "shout")]       # the last choice wins and stands last
    assert pick([rule("i", "hero", "it is her")], "i", "shout") == [rule("i", "shout", "it is her")]               # the reason stays
    assert pick([rule("I", "hero")], "i", "shout") == [rule("i", "shout")]


def test_another_place_is_another_rule():
    c = [rule("i", "hero", kind="chorus")]; got = pick(c, "i", "shout"); assert got == c + [rule("i", "shout")]


def test_a_rule_that_says_nothing_new_goes():
    assert pick([rule("i", "hero")], "i", "body") == []
    everyone = {"kind": "chorus", "role": "accent"}
    assert pick([everyone, rule("free", "hero")], "free", "accent") == [everyone]
    assert pick([], "fly", "hero", hero=["fly"]) == [] and pick([], "fly", "body", hero=["fly"]) == [rule("fly", "body")]
    assert pick([rule("nobody", "hero")], "nobody", "shout") == [rule("nobody", "shout")]      # a word that is not sung here


def test_tidy_changes_no_word():
    cast = [rule("i", "hero"), rule("i", "shout"), {"kind": "chorus", "role": "accent"}, rule("i", "name", kind="verse"), rule("i", "hero", kind="verse"), rule("i", "shout"), rule("i", "shout")]
    t = lyrics.tidy_cast(cast); assert len(t) == 3 and roles({"cast": cast}) == roles({"cast": t})
    assert t[0] == {"kind": "chorus", "role": "accent"} and lyrics.tidy_cast(None) == []


def test_idle():
    cast = [rule("i", "shout", kind="chorus"), rule("i", "shout"), rule("nobody", "hero"), rule("fly", "hero"), rule("fly", "name")]; s = {"cast": cast}
    assert [r["idle"] for r in lyrics.cast_table(s, SONG)["rules"]] == [True, False, True, True, False]
    left = [r for i, r in enumerate(cast) if i not in lyrics.idle_rules(s, SONG)]; assert roles({"cast": left}) == roles(s)
    fly = [w for w, *_ in lyrics._sung(SONG) if w["core"] == "fly"] if all("core" in w for w, *_ in lyrics._sung(SONG)) else [w for w, *_ in lyrics._sung(SONG) if lyrics._core(w["text"]) == "fly"]
    assert lyrics.idle_rules({"cast": [rule("fly", "hero")], "words": {w["id"]: {"role": "name"} for w in fly}}, SONG) == [0]


if __name__ == "__main__":
    for k, f in list(globals().items()):
        if k.startswith("test_"): f(); print("ok", k)
