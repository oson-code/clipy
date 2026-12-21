#!/bin/sh
# Installs the packages for this machine's CPU that DIST_DIR/SHA256SUMS lists, and checks that
# clipy starts. Run it as
# root in a clean, throwaway Ubuntu or Debian container: scripts/test-packages.sh does that for
# each supported release, and so does the release workflow before it publishes anything.
#   scripts/check-package.sh DIST_DIR
# In turn it installs the .deb with apt and removes it, then installs the .tar.gz with
# install.sh for all users and for an ordinary user, and uninstalls it again.
set -eu

DIST=$(cd "${1:-dist}" && pwd)
UUID=clipy@osoncode.uz
APP_ID=uz.osoncode.Clipy
USER_NAME=clipytest
USER_HOME=/home/$USER_NAME
export DEBIAN_FRONTEND=noninteractive

step() { printf '\n== %s\n' "$*"; }
fail() {
    echo "FAIL: $*" >&2
    exit 1
}

# Runs a command, showing its output only when it fails.
quiet() {
    log=$(mktemp)
    if ! "$@" >"$log" 2>&1; then
        cat "$log" >&2
        rm -f "$log"
        fail "$*"
    fi
    rm -f "$log"
}

# clipy --version returns before it opens a window, but only after the dynamic linker has loaded
# every library the binary links, so it fails if one is missing or too old.
check_binary() {
    out=$("$1" --version) || fail "$1 does not start"
    [ "$out" = "clipy $VERSION" ] || fail "$1 --version printed '$out', not 'clipy $VERSION'"
    # Not every "not found" line: before glibc 2.39, ldd also names a weak version, which the
    # binary does without.
    missing=$(ldd "$1" | awk '/=> not found/ {print $1}')
    [ -z "$missing" ] || fail "$1 cannot find" $missing
    echo "$1 starts: $out"
}

# Every file the package installs, under the prefix given.
check_installed() {
    for f in bin/clipy "share/applications/$APP_ID.desktop" \
        share/icons/hicolor/256x256/apps/clipy.png \
        "share/gnome-shell/extensions/$UUID/extension.js" \
        "share/gnome-shell/extensions/$UUID/metadata.json"; do
        [ -f "$1/$f" ] || fail "$1/$f was not installed"
    done
    check_binary "$1/bin/clipy"
}

step "Checksums"
cd "$DIST"
sha256sum -c SHA256SUMS
ARCH=$(dpkg --print-architecture)
deb=$(awk '{print $2}' SHA256SUMS | grep "_$ARCH\.deb\$" || true)
tarball=$(awk '{print $2}' SHA256SUMS | grep -- "-linux-$(uname -m)\.tar\.gz\$" || true)
[ -n "$deb" ] && [ -n "$tarball" ] || fail "SHA256SUMS lists no .deb or no .tar.gz for $ARCH"
VERSION=$(dpkg-deb -f "$deb" Version)

# Copied to a folder that apt's _apt user and the test user can read, wherever DIST is mounted.
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
cp "$deb" "$tarball" "$WORK/"
chmod 755 "$WORK"
chmod 644 "$WORK"/*
cd "$WORK"

# In a subshell: os-release sets VERSION too.
SYSTEM=$(. /etc/os-release && echo "$PRETTY_NAME")
echo "clipy $VERSION on $SYSTEM, $ARCH"

step "Install $deb with apt, without recommended packages"
quiet apt-get update
quiet apt-get install -y --no-install-recommends "./$deb"
check_installed /usr
[ -f /usr/share/doc/clipy/copyright ] || fail "the .deb has no /usr/share/doc/clipy/copyright"
# Loaded at run time, so ldd does not check it.
ldconfig -p | grep -q 'libayatana-appindicator3\.so\.1' ||
    fail "the .deb did not pull in libayatana-appindicator3.so.1"

step "Remove the .deb"
quiet apt-get remove -y clipy
[ ! -e /usr/bin/clipy ] || fail "apt remove left /usr/bin/clipy"
[ ! -e "/usr/share/gnome-shell/extensions/$UUID" ] || fail "apt remove left the GNOME extension"
# The libraries the .deb pulled in stay, as INSTALL.md has tar.gz users install them.

name=${tarball%.tar.gz}
tar xzf "$tarball"

# The installer warns instead of failing when libraries are missing, so its output is checked.
run_installer() {
    out=$("$@" 2>&1) || {
        echo "$out" >&2
        fail "$*"
    }
    echo "$out"
    case $out in *"Missing libraries"*) fail "install.sh reports missing libraries" ;; esac
}

step "Install $tarball for all users: sudo ./install.sh"
run_installer "$WORK/$name/install.sh"
check_installed /usr/local
run_installer "$WORK/$name/install.sh" --uninstall
[ -z "$(find /usr/local -path '*clipy*' -type f)" ] || fail "install.sh --uninstall left files in /usr/local"

step "Install $tarball for one user: ./install.sh"
useradd -m "$USER_NAME"
as_user() { runuser -u "$USER_NAME" -- env HOME="$USER_HOME" "$@"; }
as_user tar -C "$USER_HOME" -xzf "$WORK/$tarball"
run_installer as_user "$USER_HOME/$name/install.sh"
check_installed "$USER_HOME/.local"
[ "$(stat -c %U "$USER_HOME/.local/bin/clipy")" = "$USER_NAME" ] || fail "~/.local/bin/clipy is not the user's"
# Exec=clipy would need ~/.local/bin on PATH, so install.sh writes the full path.
grep -qx "Exec=\"$USER_HOME/.local/bin/clipy\"" "$USER_HOME/.local/share/applications/$APP_ID.desktop" ||
    fail "the desktop entry does not start $USER_HOME/.local/bin/clipy"
run_installer as_user "$USER_HOME/$name/install.sh" --uninstall
[ -z "$(find "$USER_HOME/.local" -type f)" ] || fail "install.sh --uninstall left files in ~/.local"

step "All checks passed: clipy $VERSION on $SYSTEM"
