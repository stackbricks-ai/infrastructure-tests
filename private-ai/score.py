"""Decides if an answer is right, if it admits that the documents lack the answer, and in which language it is."""
import re

UNKNOWN = re.compile(r"nu am g[ăa]sit|nu am informa|nu (?:se )?(?:con[țt]in|men[țt]ioneaz|specific|precizeaz|apare)|nu (?:este|sunt|e) (?:men[țt]ionat|specificat|precizat|indicat)|"
                     r"did not find|not find (?:the|an) answer|(?:do|does|did) not (?:contain|mention|specify|state|say|provide|include)|(?:is|are) not (?:mentioned|specified|stated|provided)|no information|nicio informa[țt]ie", re.I)
RO = set("este sunt și de la în pe cu pentru nu se din care până cel mult după lei zile fi are au un o să am răspunsul documente".split())
EN = set("the is are of to in and for not by with it on at was has have be from days euros did find answer documents".split())


def has(x, a):   # a number must stand alone: 2 is not found in 23, nor 6 in 4.6.2
    x, a = x.lower(), a.lower()
    return bool(re.search(rf"(?<![\d.,]){re.escape(x)}(?![.,]?\d)", a)) if x[0].isdigit() and x[-1].isdigit() else x in a


def unknown(a):
    return bool(UNKNOWN.search(a))


def good(q, a):
    if q["kind"] == "unanswerable":
        return unknown(a)
    return all(any(has(x, a) for x in (w if isinstance(w, list) else [w])) for w in q["must_contain"])


def language(a):
    """ro, en, or None when the answer is only a number or a name."""
    w = re.findall(r"[a-zăâîșțşţ]+", a.lower()); ro = sum(x in RO for x in w) + sum(c in a.lower() for c in "ăâîșț"); en = sum(x in EN for x in w)
    return None if ro == en else ("ro" if ro > en else "en")
