#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
swiftc -D TESTING Sources/Trainer.swift Sources/FTMS.swift Sources/PowerEdit.swift Sources/TrainerIdentity.swift Tests/main.swift -o build/ftms-tests
build/ftms-tests
