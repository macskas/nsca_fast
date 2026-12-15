#!/bin/bash

set -euo pipefail

cd "$(git rev-parse --show-toplevel)"

UPLOAD=0
if [ "${1:-}" = "--upload" ]; then
    UPLOAD=1
    shift
fi
if [ $# -eq 0 ]; then
    echo "usage: $0 [--upload] ubuntu-bionic|ubuntu-focal|debian-wheezy|IMAGE..." >&2
    exit 1
fi

PACKAGE_NAME=nsca-fast
PACKAGE_VERSION=$(sed -n 's/^ *PACKAGE_VERSION: *//p' .github/workflows/cmake.yml)
OUT_DIR="$PWD/Release-local"
SRC_TAR=$(mktemp --suffix=.tar)
trap 'rm -f "$SRC_TAR"' EXIT

git archive --format=tar -o "$SRC_TAR" HEAD
rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"

image_for() {
    case "$1" in
        ubuntu-bionic) echo ubuntu:18.04 ;;
        ubuntu-focal)  echo ubuntu:20.04 ;;
        debian-wheezy) echo debian:wheezy ;;
        *)             echo "$1" ;;
    esac
}

prepare_apt_for() {
    case "$1" in
        debian-wheezy|debian:wheezy)
            cat <<'EOF'
printf "deb http://archive.debian.org/debian wheezy main\ndeb http://archive.debian.org/debian-security wheezy/updates main\n" > /etc/apt/sources.list
printf 'Acquire::Check-Valid-Until "false";\nAPT::Get::AllowUnauthenticated "true";\n' > /etc/apt/apt.conf.d/99archive
EOF
            ;;
    esac
}

for target in "$@"; do
    image=$(image_for "$target")
    echo "=== $target ($image)"
    docker run --rm -i \
        -e DEBIAN_FRONTEND=noninteractive \
        -e PACKAGE_NAME="$PACKAGE_NAME" \
        -e PACKAGE_VERSION="$PACKAGE_VERSION" \
        -e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
        -v "$SRC_TAR:/src.tar:ro" \
        -v "$OUT_DIR:/out" \
        "$image" bash -s <<EOF
set -e
$(prepare_apt_for "$target")
apt-get -qq update
apt-get -y -qq --no-install-recommends install cmake g++ make libevent-dev libmcrypt-dev \
    fakeroot debhelper dh-make lsb-release dpkg-dev file >/dev/null
mkdir /build && cd /build && tar xf /src.tar
bash .github/build-debian.sh
cp Release/* /out/
chown "\$HOST_UID:\$HOST_GID" /out/*
EOF
done

ls -l "$OUT_DIR"

if [ "$UPLOAD" = 1 ]; then
    gh release upload "$PACKAGE_NAME-$PACKAGE_VERSION" "$OUT_DIR"/*
fi
