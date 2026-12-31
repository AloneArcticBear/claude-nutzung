#!/bin/bash
#claude
# Übersetzt die Logik ohne Oberfläche und führt die Tests aus.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
swiftc -swift-version 5 -parse-as-library Tests/LogicTests.swift \
  Sources/{L10n,NetworkClock,ClockLog,UsageClient,Statistics,LongTerm,Estimate,Forecast,Settings,Notifications,CloudSync,Leftover,WeeklyReview,Update,Installer,Causes}.swift -o build/logictests
python3 Tools/texte.py pruefen
CLAUDE_USAGE_LANGUAGES="$PWD/Languages" ./build/logictests
