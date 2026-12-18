#!/bin/bash
set -euo pipefail
# Use only the lab repository, even if Ubuntu mirrors are unavailable.
echo "deb [signed-by=/etc/apt/keyrings/syspulse.asc] http://$NEXUS_HOST:8081/repository/syspulse/ stable main" >/etc/apt/sources.list
apt-get -o APT::Update::Error-Mode=any update
apt-cache policy syspulse
apt-get install -y "syspulse=$EXPECTED"
dpkg -s syspulse | grep -E '^(Package|Version|Architecture|Status):'
test "$(dpkg --print-architecture)" = amd64
syspulse --version
test "$(syspulse --version)" = "syspulse $EXPECTED"
syspulse
