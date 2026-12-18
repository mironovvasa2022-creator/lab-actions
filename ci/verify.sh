#!/bin/bash
set -euo pipefail
# Use only the lab repository, even if Ubuntu mirrors are unavailable.
echo "deb [signed-by=/etc/apt/keyrings/syspulse.asc] http://$NEXUS_HOST:8081/repository/syspulse/ stable main" >/etc/apt/sources.list
# Nexus publishes the signed index asynchronously after accepting a POST.
sleep 4
for attempt in 1 2 3 4 5; do
    if apt-get -o APT::Update::Error-Mode=any update &&
       apt-get install -y "syspulse=$EXPECTED"; then
        break
    fi
    sleep 3
done
test "$(dpkg-query -W -f='${Version}' syspulse)" = "$EXPECTED"
apt-cache policy syspulse
dpkg -s syspulse | grep -E '^(Package|Version|Architecture|Status):'
test "$(dpkg --print-architecture)" = amd64
syspulse --version
test "$(syspulse --version)" = "syspulse $EXPECTED"
syspulse
