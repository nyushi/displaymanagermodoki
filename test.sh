#!/bin/sh
set -eu
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
swiftc -parse-as-library Sources/DisplayManager/RefreshPolicy.swift Tests/PolicyTests.swift -o "$tmp/policy-tests"
"$tmp/policy-tests"
