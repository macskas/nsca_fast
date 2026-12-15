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
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

BUILD_DEPS="cmake g++ make libevent-dev libmcrypt-dev fakeroot debhelper dh-make lsb-release dpkg-dev file"

git archive --format=tar -o "$WORK/src.tar" HEAD
git show HEAD:.github/wheezy-apt.sh > "$WORK/wheezy-apt.sh"
mkdir -p "$WORK/verified"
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

is_wheezy() {
    case "$1" in
        debian-wheezy|debian:wheezy) return 0 ;;
        *) return 1 ;;
    esac
}

fetch_verified_wheezy_release() {
    [ -e "$WORK/verified.done" ] && return
    docker run --rm -i \
        -e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
        -v "$WORK/wheezy-apt.sh:/wheezy-apt.sh:ro" \
        -v "$WORK/verified:/verified" \
        debian:trixie bash -s <<'EOF'
set -e
apt-get -qq update
DEBIAN_FRONTEND=noninteractive apt-get -y -qq --no-install-recommends install ca-certificates curl gpgv debian-archive-keyring >/dev/null
bash /wheezy-apt.sh fetch-release /verified
chown -R "$HOST_UID:$HOST_GID" /verified
EOF
    touch "$WORK/verified.done"
}

install_deps_for() {
    if is_wheezy "$1"; then
        cat <<EOF
rm -f /etc/apt/apt.conf.d/docker-clean
bash /wheezy-apt.sh setup /verified >/dev/null
bash /wheezy-apt.sh install /verified --no-install-recommends $BUILD_DEPS >/dev/null
EOF
    else
        cat <<EOF
apt-get -qq update
apt-get -y -qq --no-install-recommends install $BUILD_DEPS >/dev/null
EOF
    fi
}

for target in "$@"; do
    image=$(image_for "$target")
    echo "=== $target ($image)"
    is_wheezy "$target" && fetch_verified_wheezy_release
    docker run --rm -i \
        -e DEBIAN_FRONTEND=noninteractive \
        -e PACKAGE_NAME="$PACKAGE_NAME" \
        -e PACKAGE_VERSION="$PACKAGE_VERSION" \
        -e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
        -v "$WORK/src.tar:/src.tar:ro" \
        -v "$WORK/wheezy-apt.sh:/wheezy-apt.sh:ro" \
        -v "$WORK/verified:/verified:ro" \
        -v "$OUT_DIR:/out" \
        "$image" bash -s <<EOF
set -e
$(install_deps_for "$target")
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
