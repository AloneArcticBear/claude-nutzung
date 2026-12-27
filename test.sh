#!/bin/bash
#claude
# Übersetzt die Logik ohne Oberfläche und führt die Tests aus.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
swiftc -swift-version 5 -parse-as-library Tests/LogicTests.swift \
  Sources/{UsageClient,Statistics,Estimate,Forecast,Settings,Notifications,CloudSync}.swift -o build/logictests
./build/logictests
