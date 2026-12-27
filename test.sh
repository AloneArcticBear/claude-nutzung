#!/bin/bash
#claude
# Übersetzt die Logik ohne Oberfläche und führt die Tests aus.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
swiftc -swift-version 5 -parse-as-library Tests/LogicTests.swift \
  Sources/{L10n,UsageClient,Statistics,LongTerm,Estimate,Forecast,Settings,Notifications,CloudSync,WeeklyReview,Update}.swift -o build/logictests
./build/logictests
