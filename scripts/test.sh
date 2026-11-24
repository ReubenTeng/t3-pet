#!/bin/sh
# Run the test suite. The explicit plugin path works around a defect in
# Command Line Tools 27.2: incremental builds lose the Swift Testing macro
# plugin ("plugin for module 'TestingMacros' not found").
set -e
cd "$(dirname "$0")/.."
exec swift test -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing "$@"
