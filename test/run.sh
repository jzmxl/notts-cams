#!/bin/bash
# Checks the camera list and the route matching. Works on a Mac or on Linux with swiftc.
set -e
cd "$(dirname "$0")"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
${SWIFTC:-swiftc} -swift-version 5 -o "$T/test" ../ios/Sources/Core.swift main.swift
"$T/test" "$PWD"
