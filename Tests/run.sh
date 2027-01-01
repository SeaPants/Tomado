#!/bin/sh
# ロジックのテスト。画面を出さず、一時フォルダをホームにして動かすので、手元の Tomado のデータには触らない
set -e
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/home"
sed 's/^@main//' Tomado/TomadoApp.swift > "$work/AppNoMain.swift"
find Tomado -name '*.swift' ! -name TomadoApp.swift -print0 |
    xargs -0 swiftc -enable-bare-slash-regex -o "$work/tests" "$work/AppNoMain.swift" Tests/*.swift
# 本物の `tomado` コマンドから、テスト中のアプリの受け口を呼ぶ
swiftc -enable-bare-slash-regex -o "$work/tomado" CLI/*.swift
CFFIXED_USER_HOME="$work/home" TOMADO_CLI="$work/tomado" "$work/tests"
