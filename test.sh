#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
swiftc Sources/FTMS.swift Sources/PowerEdit.swift Sources/TrainerIdentity.swift Tests/main.swift -o build/ftms-tests
build/ftms-tests
