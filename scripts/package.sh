#!/bin/bash
# 다른 맥에 설치할 dist/release/Perch.zip을 만든다.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p dist/release
UNIVERSAL=1 scripts/build-app.sh dist/release/Perch.app
rm -f dist/release/Perch.zip
ditto -c -k --keepParent dist/release/Perch.app dist/release/Perch.zip
# 남겨 두면 실수로 열어 dist/Perch.app과 헷갈린다.
rm -rf dist/release/Perch.app
echo dist/release/Perch.zip
