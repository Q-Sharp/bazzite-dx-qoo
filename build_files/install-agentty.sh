#!/bin/bash
set -ouex pipefail

RELEASES=https://github.com/empty-user77/Agentty/releases
LATEST_URL="$(curl -fsSLI --retry 3 --retry-all-errors -o /dev/null -w '%{url_effective}' "${RELEASES}/latest")"
TAG="${LATEST_URL##*/tag/}"
[[ ${TAG} =~ ^v[0-9]+(\.[0-9]+)+$ ]]
VERSION="${TAG#v}"
RPM="Agentty-${VERSION}-linux-x86_64.rpm"

WORKDIR="$(mktemp -d)"
cd "${WORKDIR}"
curl -fsSL --retry 3 --retry-all-errors -o "${RPM}" "${RELEASES}/download/${TAG}/${RPM}"
curl -fsSL --retry 3 --retry-all-errors -o SHA256SUMS "${RELEASES}/download/${TAG}/Agentty-${VERSION}-SHA256SUMS.txt"
sha256sum --check --ignore-missing --strict SHA256SUMS
dnf5 install -y "./${RPM}"
cd /
rm -rf "${WORKDIR}"
