#claude
"""Erzeugt die Screenshots für die README mit erfundenen Beispieldaten.

python3 Tools/screenshots.py [Ordner] [Release-Texte, der neueste zuerst]

Braucht vorher ./build.sh und das Paket Pillow. Eigene Daten der App bleiben unberührt.
"""
import datetime
import json
import os
import pathlib
import random
import re
import shutil
import subprocess
import sys
import tempfile
import time

from PIL import Image, ImageDraw, ImageFilter

ROOT = pathlib.Path(__file__).resolve().parent.parent
APP = ROOT / "build/Claude Nutzung.app/Contents/MacOS/ClaudeNutzung"
MACS = ("MacBook Pro", "Mac mini")
OPUS, SONNET, HAIKU = "claude-opus-5-6", "claude-sonnet-5-6", "claude-haiku-5-5"
PRICE = {OPUS: 4, SONNET: 2, HAIKU: 0.1}
# Mac, Projekt, Modell, deutscher und englischer Titel
CHATS = [
    (0, "weather-app", OPUS, "Regenradar einbauen", "Add rain radar"),
    (0, "portfolio-site", SONNET, "Startseite neu gestalten", "Redesign the home page"),
    (0, "chess-bot", OPUS, "Eröffnungen beibringen", "Teach it openings"),
    (0, "weather-app", SONNET, "Tests für die Vorhersage", "Tests for the forecast"),
    (1, "recipe-box", OPUS, "", ""),
    (0, "chess-bot", HAIKU, "Tippfehler aufräumen", "Clean up typos"),
    (1, "budget-tool", SONNET, "", ""),
]


def iso(stamp):
    return datetime.datetime.fromtimestamp(stamp, datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z")


def sample(folder, german, now):
    """Zwei Macs mit Protokollen über mehrere Monate und dem Limit-Verlauf der letzten 29 Tage."""
    rng = random.Random(11)
    logs, history = {}, []
    (folder / "sync").mkdir()
    week_reset, session_reset = now + 2.3 * 86400, now + 1.7 * 3600
    first_window = session_reset - 5 * 3600 * 140
    session = week = 0.0
    number = 0

    def answer(stamp, chat, key, tokens):
        nonlocal number
        number += 1
        mac, project, model, *titles = CHATS[chat]
        path = folder / MACS[mac] / "projects" / f"-Users-a-{project}" / f"{key}.jsonl"
        if path not in logs:
            logs[path] = [{"type": "user", "cwd": f"/Users/a/{project}", "timestamp": iso(stamp)}]
            if titles[0]:
                logs[path].append({"type": "custom-title", "customTitle": titles[0 if german else 1], "sessionId": key})
        logs[path].append({"type": "assistant", "timestamp": iso(stamp), "sessionId": key, "message": {
            "id": f"m{number}", "model": model, "usage": {"input_tokens": tokens, "output_tokens": 0}}})
        return PRICE[model] * tokens / 1e6

    # Ältere Monate nur für die Langzeit-Statistik
    for back in range(30, 230):
        for _ in range(rng.randint(12, 40 + (230 - back) // 5)):
            answer(now - back * 86400 + rng.randint(0, 40000), rng.randrange(len(CHATS)), f"alt{back // 9}", rng.randint(30000, 130000))

    stamp, window, chat, until, key = now - 29 * 86400, -1, 0, 0, ""
    while stamp < now:
        hour = datetime.datetime.fromtimestamp(stamp).hour
        current = int((stamp - first_window) // (5 * 3600))
        if current != window:
            window, session = current, 0.0
        if (week_reset - stamp) % (7 * 86400) < 120:
            week = 0.0
        if stamp >= until:
            busy = rng.random() < (0.75 if 9 <= hour <= 22 else 0.06)
            chat = rng.choices(range(len(CHATS)), (6, 4, 4, 3, 4, 2, 2))[0] if busy else None
            until = stamp + rng.randint(20, 90) * 60
            key = f"c{chat}-{int((now - stamp) // (8 * 86400))}"
        if chat is not None and rng.random() < 0.6 and session < 93:
            cost = answer(stamp, chat, key, rng.randint(12000, 60000))
            session, week = session + cost * 8, min(week + cost * 0.55, 97)
        if rng.random() < 0.02 and session < 93:
            session += rng.randint(1, 3)
        history.append({"date": stamp - 978307200 + 1, "session": round(session), "week": round(week),
                        "sessionReset": first_window + (window + 1) * 5 * 3600 - 978307200, "weekReset": week_reset - 978307200})
        stamp += 120
    for path, lines in logs.items():
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text("".join(json.dumps(line) + "\n" for line in lines))
    for mac in MACS:
        data = folder / mac / "data"
        data.mkdir(parents=True)
        (data / "verlauf.json").write_text(json.dumps(history))
        (data / "abgleich.json").write_text("[]")

    limits = {"five_hour": (session, session_reset), "seven_day": (week, week_reset)}
    reply = {"type": "control_response", "response": {
        "subtype": "success", "request_id": re.search(r'requestID = "([^"]+)"', (ROOT / "Sources/UsageClient.swift").read_text())[1],
        "response": {"subscription_type": "pro", "rate_limits": {
            name: {"utilization": float(round(value)), "resets_at": iso(reset)} for name, (value, reset) in limits.items()}}}}
    cli = folder / "claude"
    cli.write_text("#!/bin/sh\nread x\ncat <<'X'\n" + json.dumps(reply) + "\nX\n")
    cli.chmod(0o755)
    return history


def steepest(history, now):
    """Stunden seit der Mitte des steilsten Anstiegs der letzten 24 Stunden, der nicht am Rand liegt."""
    recent = [point for point in history if now - 21 * 3600 < point["date"] + 978307200 < now - 3 * 3600]
    best = max(range(len(recent) - 30), key=lambda i: recent[i + 30]["session"] - recent[i]["session"])
    return (now - recent[best + 15]["date"] - 978307200) / 3600


def run(folder, mac, *arguments):
    environment = {**os.environ, "CLAUDE_USAGE_CLI": str(folder / "claude"), "CLAUDE_USAGE_DEVICE": mac,
                   "CLAUDE_USAGE_DATA": str(folder / mac / "data"), "CLAUDE_USAGE_PROJECTS": str(folder / mac / "projects"),
                   "CLAUDE_USAGE_SYNC": str(folder / "sync"), "CLAUDE_USAGE_UPDATE_URL": (folder / "releases.json").as_uri()}
    subprocess.run([APP, *arguments, "-syncEnabled", "YES", "-syncFolder", "", "-intervalMinutes", "5", "-colorMode", "traffic"],
                   env=environment, check=True, stdout=subprocess.DEVNULL, timeout=60)


def sheet(columns, target):
    """Setzt die Fenster mit Schatten in Spalten nebeneinander."""
    gap, radius = 44, 24
    width = columns[0][0].width
    size = (gap + len(columns) * (width + gap), gap + max(sum(image.height + gap for image in column) for column in columns))
    page = Image.new("RGB", size, "#e1e7ef")
    for x, column in enumerate(columns):
        left, top = gap + x * (width + gap), gap
        for image in column:
            mask = Image.new("L", image.size)
            ImageDraw.Draw(mask).rounded_rectangle((0, 0, image.width - 1, image.height - 1), radius, fill=255)
            shadow = Image.new("L", size)
            shadow.paste(mask.point(lambda value: value // 4), (left, top + 8))
            page.paste("#46566e", mask=shadow.filter(ImageFilter.GaussianBlur(14)))
            page.paste(image, (left, top), mask)
            top += image.height + gap
    page.save(target, optimize=True)


def shoot(folder, language, notes, target):
    german = language == "german"
    now = time.time()
    history = sample(folder, german, now)
    version = re.search(r"ShortVersionString</key><string>([^<]+)", (ROOT / "build.sh").read_text())[1]
    major, minor = map(int, version.split(".")[:2])
    (folder / "releases.json").write_text(json.dumps([
        {"tag_name": f"v{major}.{minor - index}", "body": text, "published_at": iso(now - index * 2 * 86400)} for index, text in enumerate(notes)]))
    for mac in reversed(MACS):
        run(folder, mac, "--stats")
        # In den Beispieldaten fehlt nichts, daher auch kein Hinweis auf gelöschte Protokolle.
        archive = folder / mac / "data/tage.json"
        days = json.loads(archive.read_text())
        days["completeSince"] = min(day["day"] for day in days["days"])[:8] + "01"
        archive.write_text(json.dumps(days))
    for file in (folder / "sync").iterdir():
        file.unlink()
    run(folder, MACS[1], "--stats")
    pages = {
        "limits": ["limits"],
        "history": ["statistics", "-previewPage", "overview", "-historyHours", "24", "-previewClick", f"{steepest(history, now):.3f}"],
        "projects": ["statistics", "-previewPage", "projects", "-previewRange", "7"],
        "tokens": ["statistics", "-previewPage", "tokens", "-previewRange", "14"],
        "times": ["statistics", "-previewPage", "times"],
        "months": ["statistics", "-previewPage", "tokens", "-previewRange", "0"],
    }
    if notes:
        pages["changes"] = ["limits", "-previewChangelog", "YES"]
    images = {}
    for name, arguments in pages.items():
        run(folder, MACS[0], "--snapshot", str(folder / f"{name}.png"), *arguments, "-language", language)
        images[name] = Image.open(folder / f"{name}.png").convert("RGB")
    code = "de" if german else "en"
    sheet([[images["limits"], images["times"]], [images["history"]], [images["projects"]]], target / f"screenshots-{code}.png")
    sheet([[images["tokens"]], [images["months"]]] + ([[images["changes"]]] if notes else []), target / f"statistics-{code}.png")


def main():
    target = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "docs"
    notes = [pathlib.Path(name).read_text() for name in sys.argv[2:]]
    target.mkdir(parents=True, exist_ok=True)
    for language in ("german", "english"):
        folder = pathlib.Path(tempfile.mkdtemp(prefix="claude-nutzung-"))
        try:
            shoot(folder, language, notes, target)
        finally:
            shutil.rmtree(folder)


main()
