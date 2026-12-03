#!/bin/zsh
# Builds and runs the tests (no Xcode needed). Needs the spec submodule:
#   git submodule update --init
set -euo pipefail
cd "${0:A:h}/.."
mkdir -p build
./tools/embed-skill.sh
all=(${(f)"$(print -l Sources/**/*.swift)"})
sources=(${all:#Sources/main.swift})
swiftc -O -o build/repeatcrop "${all[@]}"
swiftc -O -o build/repeatandcrop-tests Tests/main.swift "${sources[@]}"
build/repeatandcrop-tests "$PWD" "$PWD/build/repeatcrop"
