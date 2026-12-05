#!/bin/bash
# Build opd2413-stylus from this repository.
# Usage: build-stylus-rpm.sh PKGVER PKGREL
set -euo pipefail

pkgver=${1:?package version}
pkgrel=${2:?package release}
repo=$(cd "$(dirname "$0")/.." && pwd)
top=${repo}/out/rpmbuild
mkdir -p "${top}"

rm -f "${top}/RPMS/noarch"/opd2413-stylus-*.rpm
rpmbuild -bb \
    --define "_topdir ${top}" \
    --define "pkgver ${pkgver}" \
    --define "pkgrel ${pkgrel}" \
    --define "srcdir ${repo}/stylus" \
    "${repo}/packaging/opd2413-stylus/opd2413-stylus.spec" >"${top}/opd2413-stylus-build.log" 2>&1 \
    || { tail -30 "${top}/opd2413-stylus-build.log" >&2; exit 1; }

find "${top}/RPMS" -name "opd2413-stylus-${pkgver}-${pkgrel}.*.rpm" -exec sha256sum {} +
