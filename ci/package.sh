#!/bin/bash
set -euo pipefail
ver=$(awk -F'"' '/^const Version = / {print $2}' main.go)
[[ $ver =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
root=$(mktemp -d)
chmod 755 "$root"
export SOURCE_DATE_EPOCH=1704067200
mkdir -p "$root/DEBIAN" "$root/usr/bin"
install -m755 dist/syspulse "$root/usr/bin/syspulse"
cat > "$root/DEBIAN/control" <<CONTROL
Package: syspulse
Version: $ver
Section: utils
Priority: optional
Architecture: amd64
Maintainer: DevOps Team <devops@example.com>
Description: Lightweight CLI tool for a system health snapshot
 Reads /proc and reports uptime, load average and memory info.
Depends: libc6 (>= 2.17)
CONTROL
deb=dist/syspulse_${ver}_amd64.deb
dpkg-deb -Zxz --build --root-owner-group "$root" "$deb"
dpkg-deb -I "$deb"
dpkg-deb -c "$deb"
echo "$ver" > dist/version
