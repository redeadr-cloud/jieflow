#!/bin/bash
set -eu
cd "$(dirname "$0")"
swiftc -module-cache-path .build/cache Sources/{Engine,SystemProxy,Model,Inspector,Tunnel,Routes}.swift Tests/Smoke.swift -o .build/smoke
python3 Tests/run.py "$@"
swiftc -module-cache-path .build/cache Sources/{Engine,SystemProxy,Model,Inspector,Tunnel,Routes}.swift Tests/TunnelConfig.swift -o .build/tun-test
.build/tun-test
/bin/sh -n .build/tun-command.sh
JieFlow.app/Contents/Helpers/mihomo -d "$PWD/.build" -t -f "$PWD/.build/tun.json"
python3 Tests/dns_bridge.py
python3 Tests/inspector_test.py --app

swiftc -module-cache-path .build/cache Sources/{Engine,SystemProxy,Model,Inspector,Tunnel,Routes}.swift Tests/PrivacyChecks.swift -o .build/privacy-check
.build/privacy-check
