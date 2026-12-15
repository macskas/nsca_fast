#!/bin/bash
# Authenticated apt for Debian wheezy from archive.debian.org.
#
# The wheezy archive keys have expired, so wheezy's own apt rejects the Release
# signatures. fetch-release (run on a current Debian) checks them with gpgv against
# the removed-keys keyring; on wheezy, apt's lists are accepted only if every Release
# is byte-identical to a verified one and every index matches the SHA256 listed in it.
# wheezy's apt predates the CVE-2019-3462 fix, so its own .deb hash check is not
# trusted either: packages are downloaded first, every .deb in the archive cache is
# checked against the verified indexes, and only then installed.
set -euo pipefail

die() { echo "wheezy-apt: ERROR: $*" >&2; exit 1; }

ARCHIVE=http://archive.debian.org
DISTS="debian/dists/wheezy debian-security/dists/wheezy/updates"
KEYRING=/usr/share/keyrings/debian-archive-removed-keys.gpg

usage() {
    cat >&2 <<USAGE
usage: $0 fetch-release <outdir>
       $0 setup <verified_dir>
       $0 install <verified_dir> <package>...
       $0 fix <verified_dir>                  (apt-get -f install)
       $0 verify-lists <verified_dir> <lists_dir>
       $0 verify-debs <lists_dir> <archives_dir>
USAGE
    exit 2
}

lists_name() {
    echo "archive.debian.org_$(echo "$1" | tr / _)_Release"
}

cmd_fetch_release() {
    local out="$1"
    local d f
    [ -r "$KEYRING" ] || die "keyring not readable: $KEYRING (install debian-archive-keyring)"
    mkdir -p "$out"
    for d in $DISTS; do
        f="$out/$(lists_name "$d")"
        curl -fsS -o "$f" "$ARCHIVE/$d/Release" || die "download failed: $ARCHIVE/$d/Release"
        curl -fsS -o "$f.gpg" "$ARCHIVE/$d/Release.gpg" || die "download failed: $ARCHIVE/$d/Release.gpg"
        gpgv --keyring "$KEYRING" "$f.gpg" "$f" || die "bad signature on $ARCHIVE/$d/Release"
        rm -f "$f.gpg"
        echo ">> wheezy-apt: verified $d"
    done
}

release_sha256() {
    awk -v want="$2" '
        /^SHA256:/ { s = 1; next }
        /^[^ ]/    { s = 0 }
        s && $3 == want { print $1; exit }
    ' "$1"
}

cmd_verify_lists() {
    local verified="$1"
    local lists="$2"
    local rel base n=0 idx prefix path want got
    for rel in "$lists"/*_Release; do
        [ -e "$rel" ] || die "no Release file in $lists"
        base=$(basename "$rel")
        [ -f "$verified/$base" ] || die "$base has no verified counterpart in $verified"
        cmp -s "$rel" "$verified/$base" || die "$base differs from the gpgv-verified copy"
        n=$((n + 1))
    done
    [ "$n" -gt 0 ] || die "no Release file in $lists"

    for idx in "$lists"/*; do
        base=$(basename "$idx")
        case "$base" in *_Release|lock|partial) continue ;; esac
        want=""
        for rel in "$lists"/*_Release; do
            prefix=$(basename "$rel" _Release)
            case "$base" in "${prefix}_"*) ;; *) continue ;; esac
            path=$(echo "${base#"${prefix}_"}" | tr _ /)
            want=$(release_sha256 "$rel" "$path")
            [ -n "$want" ] && break
        done
        [ -n "$want" ] || die "$base is not listed in any verified Release"
        got=$(sha256sum "$idx" | cut -d' ' -f1)
        [ "$got" = "$want" ] || die "$base: sha256 $got does not match the verified Release ($want)"
    done
    echo ">> wheezy-apt: $n Release file(s) and their indexes verified"
}

packages_sha256() {
    local f
    for f in "$1"/*_Packages "$1"/*_Packages.gz; do
        [ -e "$f" ] || continue
        case "$f" in *.gz) gzip -dc "$f" ;; *) cat "$f" ;; esac
        echo
    done | awk '
        /^Package: /      { p = $2 }
        /^Version: /      { v = $2 }
        /^Architecture: / { a = $2 }
        /^SHA256: /       { h = $2 }
        /^$/ { if (p != "" && h != "") print p " " v " " a " " h; p = v = a = h = "" }
    '
}

cmd_verify_debs() {
    local lists="$1"
    local archives="$2"
    local table deb key want got n=0
    table=$(packages_sha256 "$lists")
    [ -n "$table" ] || die "no Packages index with SHA256 fields in $lists"
    for deb in "$archives"/*.deb; do
        [ -e "$deb" ] || continue
        key="$(dpkg-deb -f "$deb" Package) $(dpkg-deb -f "$deb" Version) $(dpkg-deb -f "$deb" Architecture)"
        want=$(printf '%s\n' "$table" | awk -v k="$key" '$1 " " $2 " " $3 == k { print $4 }' | sort -u)
        [ -n "$want" ] || die "$(basename "$deb") ($key) is not in the verified Packages indexes"
        got=$(sha256sum "$deb" | cut -d' ' -f1)
        case "
$want
" in
            *"
$got
"*) ;;
            *) die "$(basename "$deb"): sha256 $got does not match the verified index ($(echo $want))" ;;
        esac
        n=$((n + 1))
    done
    echo ">> wheezy-apt: $n downloaded .deb file(s) verified"
}

APT_OPTS="-o Acquire::http::AllowRedirect=false -o APT::Get::AllowUnauthenticated=true -y"

apt_verified() {
    local verified="$1"
    shift
    cmd_verify_lists "$verified" /var/lib/apt/lists
    # shellcheck disable=SC2086
    apt-get $APT_OPTS --download-only "$@" || die "apt-get --download-only $* failed"
    cmd_verify_debs /var/lib/apt/lists /var/cache/apt/archives
    # shellcheck disable=SC2086
    apt-get $APT_OPTS --no-download "$@" || die "apt-get $* failed"
}

cmd_setup() {
    local verified="$1"
    local d
    : > /etc/apt/sources.list
    for d in $DISTS; do
        case "$d" in
            debian/*)          echo "deb $ARCHIVE/debian wheezy main" ;;
            debian-security/*) echo "deb $ARCHIVE/debian-security wheezy/updates main" ;;
        esac >> /etc/apt/sources.list
    done
    rm -f /etc/apt/sources.list.d/*.list
    apt-get -o Acquire::Check-Valid-Until=false -o Acquire::http::AllowRedirect=false update \
        || die "apt-get update failed"
    cmd_verify_lists "$verified" /var/lib/apt/lists
}

case "${1:-}" in
    fetch-release) [ $# -eq 2 ] || usage; cmd_fetch_release "$2" ;;
    setup)         [ $# -eq 2 ] || usage; cmd_setup "$2" ;;
    install)       [ $# -ge 3 ] || usage; v="$2"; shift 2; apt_verified "$v" install "$@" ;;
    fix)           [ $# -eq 2 ] || usage; apt_verified "$2" -f install ;;
    verify-lists)  [ $# -eq 3 ] || usage; cmd_verify_lists "$2" "$3" ;;
    verify-debs)   [ $# -eq 3 ] || usage; cmd_verify_debs "$2" "$3" ;;
    *) usage ;;
esac
