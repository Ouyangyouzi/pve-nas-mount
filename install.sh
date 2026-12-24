#!/usr/bin/env bash
# pve-nas-mount one-line installer for Proxmox VE
#
#   curl -fsSL https://raw.githubusercontent.com/Ouyangyouzi/pve-nas-mount/main/install.sh | bash
#   curl -fsSL .../install.sh | bash -s -- --version 1.0.0
#   curl -fsSL .../install.sh | bash -s -- --uninstall
#   curl -fsSL .../install.sh | bash -s -- --purge
#
# Downloads the latest release .deb from GitHub, verifies its SHA256 checksum
# and installs it with apt (which also resolves the dependencies).
#
# Environment overrides:
#   PVE_NAS_REPO=owner/repo     change the GitHub repository
#   PVE_NAS_FORCE=1             skip the "is this a Proxmox VE host?" check
#
# This file is part of pve-nas-mount, licensed under AGPL-3.0-or-later.
set -euo pipefail

REPO="${PVE_NAS_REPO:-Ouyangyouzi/pve-nas-mount}"
VERSION=""
UNINSTALL=0
PURGE=0
LOCAL_DEB=""

usage() {
    cat <<USAGE
pve-nas-mount installer

Usage:
  install.sh [--version X.Y.Z] [--deb /path/to/file.deb]
  install.sh --uninstall
  install.sh --purge

Options:
  --version X.Y.Z   install a specific release instead of the latest one
  --deb FILE        install a local .deb (skip download; for development)
  --uninstall       remove the package (keeps mount config and fstab blocks)
  --purge           remove the package and plugin runtime files
  -h, --help        show this help

Environment:
  PVE_NAS_REPO=owner/repo   GitHub repository (default: $REPO)
  PVE_NAS_FORCE=1           do not check for /usr/share/pve-manager
USAGE
}

while [ $# -gt 0 ]; do
    case "$1" in
        --version)
            VERSION="${2:-}"
            shift 2
            ;;
        --version=*)
            VERSION="${1#*=}"
            shift
            ;;
        --deb)
            LOCAL_DEB="${2:-}"
            shift 2
            ;;
        --uninstall)
            UNINSTALL=1
            shift
            ;;
        --purge)
            UNINSTALL=1
            PURGE=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

if [ "$(id -u)" -ne 0 ]; then
    echo "Please run as root (e.g. via 'curl ... | sudo bash')." >&2
    exit 1
fi

if [ "$UNINSTALL" = 1 ]; then
    if command -v apt-get >/dev/null 2>&1; then
        if [ "$PURGE" = 1 ]; then
            DEBIAN_FRONTEND=noninteractive apt-get purge -y pve-nas-mount
        else
            DEBIAN_FRONTEND=noninteractive apt-get remove -y pve-nas-mount
        fi
    else
        if [ "$PURGE" = 1 ]; then
            dpkg --purge pve-nas-mount
        else
            dpkg --remove pve-nas-mount
        fi
    fi
    echo
    echo "pve-nas-mount removed."
    echo "Kept on purpose: /etc/pve/priv/nas-mounts.json, /etc/nas-credentials/ and the"
    echo "managed blocks in /etc/fstab. Remove them manually if you no longer need them."
    exit 0
fi

if [ ! -d /usr/share/pve-manager ] && [ -z "${PVE_NAS_FORCE:-}" ]; then
    echo "This does not look like a Proxmox VE host (/usr/share/pve-manager is missing)." >&2
    echo "Set PVE_NAS_FORCE=1 to install anyway." >&2
    exit 1
fi

for tool in curl dpkg; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "Missing required tool: $tool" >&2
        exit 1
    fi
done

TMPDIR="$(mktemp -d)"
cleanup() { rm -rf "$TMPDIR"; }
trap cleanup EXIT

if [ -n "$LOCAL_DEB" ]; then
    if [ ! -f "$LOCAL_DEB" ]; then
        echo "Local package not found: $LOCAL_DEB" >&2
        exit 1
    fi
    DEB="$LOCAL_DEB"
    VERSION="$(basename "$DEB" | sed -n 's/^pve-nas-mount_\(.*\)_all\.deb$/\1/p')"
else
    if [ -z "$VERSION" ]; then
        echo "Looking up the latest pve-nas-mount release ..."
        api="https://api.github.com/repos/$REPO/releases/latest"
        TAG="$(curl -fsSL -H 'Accept: application/vnd.github+json' "$api" 2>/dev/null \
            | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n1 || true)"
        if [ -z "$TAG" ]; then
            # API rate limited or unavailable: follow the releases/latest redirect
            LOC="$(curl -fsSLI -o /dev/null -w '%{url_effective}' \
                "https://github.com/$REPO/releases/latest" 2>/dev/null || true)"
            TAG="${LOC##*/}"
        fi
        case "$TAG" in
            v[0-9]*)
                VERSION="${TAG#v}"
                ;;
            *)
                echo "Could not determine the latest release tag. Use --version X.Y.Z." >&2
                exit 1
                ;;
        esac
    fi
    VERSION="${VERSION#v}"
    BASE="https://github.com/$REPO/releases/download/v$VERSION"
    DEB="$TMPDIR/pve-nas-mount_${VERSION}_all.deb"
    echo "Downloading pve-nas-mount v$VERSION ..."
    if ! curl -fsSL -o "$DEB" "$BASE/pve-nas-mount_${VERSION}_all.deb"; then
        echo "Download failed: $BASE/pve-nas-mount_${VERSION}_all.deb" >&2
        echo "Does release v$VERSION exist? See https://github.com/$REPO/releases" >&2
        exit 1
    fi
    if curl -fsSL -o "$TMPDIR/SHA256SUMS" "$BASE/SHA256SUMS" 2>/dev/null; then
        if ! ( cd "$TMPDIR" && grep " pve-nas-mount_${VERSION}_all\.deb\$" SHA256SUMS | sha256sum -c - >/dev/null ); then
            echo "SHA256 checksum verification FAILED - aborting." >&2
            exit 1
        fi
        echo "SHA256 checksum OK"
    else
        echo "Warning: SHA256SUMS not available for v$VERSION, skipping checksum check" >&2
    fi
fi

echo "Installing $DEB ..."
if command -v apt-get >/dev/null 2>&1; then
    if ! DEBIAN_FRONTEND=noninteractive apt-get install -y "$DEB"; then
        echo "First attempt failed, refreshing package lists, fixing dependencies and retrying ..." >&2
        DEBIAN_FRONTEND=noninteractive apt-get update -qq || true
        DEBIAN_FRONTEND=noninteractive apt-get -f install -y || true
        DEBIAN_FRONTEND=noninteractive apt-get install -y "$DEB"
    fi
else
    if ! dpkg -i "$DEB"; then
        echo "dpkg -i failed, trying to fix dependencies ..." >&2
        apt-get update -qq || true
        apt-get -f install -y
        dpkg -i "$DEB"
    fi
fi

echo
echo "pve-nas-mount ${VERSION:+v$VERSION }installed."
echo "Refresh the PVE web UI (Ctrl+F5), then use:"
echo "  * Node -> Disks -> NAS Mounts            manage NFS / SMB mounts"
echo "  * Datacenter -> Storage -> Add           \"NAS mount: NFS/SMB (pve-nas-mount)\""
echo "  * Container -> Resources -> Add         \"Mount point (NAS / bind)\""
