#!/bin/zsh
# Builds and runs the tests (no Xcode needed). Needs the spec submodule:
#   git submodule update --init
set -euo pipefail
cd "${0:A:h}/.."
mkdir -p build
sources=(${(f)"$(print -l Sources/**/*.swift | grep -v -e '^Sources/main.swift$')"})
swiftc -O -o build/repeatandcrop-tests Tests/main.swift "${sources[@]}"
build/repeatandcrop-tests "$PWD"
