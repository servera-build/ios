#!/bin/zsh
# Holds what Add understands to the dashboard's own cases (web/src/features/add/*.test.ts), in a
# few seconds and without the app: tools/add/check.sh ../servera
set -e
cd ${0:a:h}/../..
servera=${1:-../servera}
out=$(mktemp -d)
trap "rm -rf $out" EXIT
swiftc -swift-version 6 -Onone -o $out/check Servera/Pages/Add/Add{Pattern,Run,Understand,Names,Schedule,Models,Find}.swift tools/add/main.swift
$out/check $servera/templates
