#claude
"""Übersetzungen pflegen. Deutsch und Englisch stehen im Code, alle anderen Sprachen in Languages/*.json.

python3 Tools/texte.py liste     zeigt alle Texte: Nummer, Englisch (der Schlüssel), Deutsch
python3 Tools/texte.py pruefen   findet fehlende, überflüssige und fehlerhafte Übersetzungen
"""
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent


def literal(source, i):
    """Liest das Swift-Textliteral ab source[i]. Eingesetzte Werte werden zu %1, %2 und so weiter."""
    text, count, i = "", 0, i + 1
    while source[i] != '"':
        if source[i] != "\\":
            text, i = text + source[i], i + 1
        elif source[i + 1] == "(":
            count += 1
            text, i = f"{text}%{count}", closing(source, i + 1)
        else:
            text, i = text + {"n": "\n", "t": "\t"}.get(source[i + 1], source[i + 1]), i + 2
    return text, i + 1


def closing(source, i):
    """Position hinter der Klammer, die zu source[i] gehört."""
    depth = 0
    while True:
        if source[i] == '"':
            i = literal(source, i)[1]
            continue
        depth += {"(": 1, ")": -1}.get(source[i], 0)
        i += 1
        if depth == 0:
            return i


def texts():
    found = {}
    for file in sorted((ROOT / "Sources").glob("*.swift")):
        source = file.read_text()
        for call in re.finditer(r"\btr\(\s*(?=\")", source):
            german, i = literal(source, call.end())
            comma = re.compile(r"\s*,\s*(?=\")").match(source, i)
            if comma:
                found.setdefault(literal(source, comma.end())[0], german)
    return found


def check():
    known, problems = texts(), 0
    marks = lambda text: sorted(set(re.findall(r"%\d", text)))
    for file in sorted((ROOT / "Languages").glob("*.json")):
        table = {key: value for key, value in json.loads(file.read_text()).items() if not key.startswith("_")}
        for key in known.keys() | table.keys():
            fault = ("fehlt" if key not in table else "nicht mehr im Code" if key not in known
                     else "leer" if not table[key].strip() else "andere Platzhalter" if marks(key) != marks(table[key]) else None)
            if fault:
                problems += 1
                print(f"FEHLT {file.name}: {fault}: {key!r}")
    print(f"Übersetzungen: {len(known)} Texte, {problems} Probleme")
    return problems == 0


if sys.argv[1:] == ["liste"]:
    for number, (english, german) in enumerate(texts().items(), 1):
        print(number, english, german, sep="\t")
elif sys.argv[1:] == ["pruefen"]:
    sys.exit(0 if check() else 1)
else:
    sys.exit(__doc__)
