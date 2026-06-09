#!/usr/bin/env bash
# set-vscode-defaults.sh
#
# Shows or sets VS Code as the default opener for:
#   *.sh  *.txt  *.md  *.c  *.h  *.cpp  *.C  *.hpp  *.mk  Makefile
#   and extensionless files (via VSCodeOpener.app — see README)
#
# Without --apply: prints the current default handler for each type and exits.
# With    --apply: registers VS Code by BOTH extension and UTI, then flushes
#                  the Launch Services database so the changes take effect.
#
# Registering by UTI is necessary because Xcode claims these UTIs at the
# system level and can override extension-only preferences.
#
# Requires: duti  →  sudo port install duti
#
# Run as your NORMAL user—do NOT use sudo.

set -euo pipefail

VERSION="1.1.0"
# When bumping the version, update it in all four places:
#   set-vscode-ext.sh                              VERSION=
#   VSCodeOpener.app/Contents/MacOS/VSCodeOpener   version comment
#   VSCodeOpener.app/Contents/Info.plist           CFBundleVersion + CFBundleShortVersionString
BUNDLE_ID="com.microsoft.VSCode"
OPENER_BUNDLE_ID="com.local.vscode-opener"
OPENER_APP="/Applications/VSCodeOpener.app"

APPLY=false

# ── Help ─────────────────────────────────────────────────────────────────────

usage() {
    cat <<EOF
$(basename "${0}") ${VERSION}

Usage: $(basename "${0}") [--apply] [-h|--help] [--version]

Shows or sets Visual Studio Code (${BUNDLE_ID}) as the default
handler for these file types:
  .sh .txt .md .c .h .cpp .C .hpp .mk  Makefile
  and extensionless files via VSCodeOpener.app (see README)

Note: each UTI may also cover uncommon legacy extensions (e.g. .cp, .mak).
See the README for details.

Without --apply   Print the current default handler for each type and exit.
  --apply         Register VS Code as the handler and flush Launch Services.
  -h, --help      Print this message and exit.
  --version       Print version and exit.

Requires duti (sudo port install duti). Run as your normal user, not root.
EOF
}

# ── Argument parsing ──────────────────────────────────────────────────────────

for arg in "$@"; do
    case "${arg}" in
        --apply)    APPLY=true ;;
        --version)  echo "$(basename "${0}") ${VERSION}"; exit 0 ;;
        -h|--help)  usage; exit 0 ;;
        *) echo "Unknown option: ${arg}" >&2; echo >&2; usage >&2; exit 1 ;;
    esac
done

# ── Preflight ────────────────────────────────────────────────────────────────

if ! command -v duti &>/dev/null; then
    echo "Error: duti not found. Install with: sudo port install duti" >&2
    exit 1
fi

# Spotlight may not find the bundle ID if indexing is disabled, a volume is
# excluded, or a fresh install hasn't been indexed yet. Fall back to the
# standard install location before giving up.
if ! mdfind "kMDItemCFBundleIdentifier == '${BUNDLE_ID}'" \
        2>/dev/null | grep -q .; then
    if [[ ! -d "/Applications/Visual Studio Code.app" ]]; then
        echo "Error: VS Code (${BUNDLE_ID}) not found." >&2
        exit 1
    fi
fi

# ── Helpers ───────────────────────────────────────────────────────────────────

PASS=0; FAIL=0

show_handler() {
    local label="${1}" key="${2}" current indicator
    current=$(duti -d "${key}" 2>/dev/null || true)
    [[ -z "${current}" ]] && current="(unknown)"
    if [[ "${current}" == "${BUNDLE_ID}" ]]; then
        indicator="✓"
    else
        indicator=" "
    fi
    printf "  %s %-40s %s\n" "${indicator}" "${label}" "${current}"
}

set_handler() {
    local label="${1}" key="${2}"
    printf "  %-40s" "${label}"
    if duti -s "${BUNDLE_ID}" "${key}" all 2>/dev/null; then
        echo "✓"; (( PASS++ )) || true
    else
        echo "✗  (failed)"; (( FAIL++ )) || true
    fi
}

# find_lsregister — locate lsregister dynamically rather than hardcoding its
# path. Apple has moved this private binary between macOS versions, so we
# search for it rather than assume a fixed location.
#
# Not finding it is non-fatal: the script's primary work — registering
# handlers via duti — has already completed before this is ever called.
# Skipping the flush means Finder's Open With menus won't update immediately,
# but the registrations are saved and take effect after a log out/in.
#
# An empty result is unexpected on a normal macOS install, but is handled
# safely: the [[ -x ]] guard in the flush block simply skips the call.
find_lsregister() {
    local path
    # Check PATH first in case Apple ever ships it there
    path=$(command -v lsregister 2>/dev/null) && { echo "${path}"; return; }
    # Fall back to searching inside CoreServices — where it has always lived;
    # the directory is small so find completes quickly
    find /System/Library/Frameworks/CoreServices.framework \
        -name lsregister -type f 2>/dev/null | head -1
}

# show_extensionless / set_extensionless — handle public.data (extensionless
# files) via VSCodeOpener.app. VS Code's Info.plist does not declare public.data
# support, so duti cannot register VS Code directly for this UTI. VSCodeOpener
# is a minimal stub app in this repo that declares public.data and passes
# opened files straight to VS Code. See the README for setup instructions.
show_extensionless() {
    local current indicator
    echo
    echo "── Extensionless files (via VSCodeOpener) ──────────────────────────────"
    if [[ ! -d "${OPENER_APP}" ]]; then
        echo "  (VSCodeOpener.app not found in /Applications — see README)"
        return
    fi
    current=$(duti -d public.data 2>/dev/null || true)
    [[ -z "${current}" ]] && current="(unknown)"
    if [[ "${current}" == "${OPENER_BUNDLE_ID}" ]]; then
        indicator="✓"
    else
        indicator=" "
    fi
    printf "  %s %-40s %s\n" "${indicator}" "public.data (extensionless/unrecognized)" "${current}"
}

set_extensionless() {
    echo
    echo "── Extensionless files (via VSCodeOpener) ──────────────────────────────"
    if [[ ! -d "${OPENER_APP}" ]]; then
        echo "  (VSCodeOpener.app not found in /Applications — skipped; see README)"
        return
    fi
    # Register VSCodeOpener with Launch Services before calling duti, in case
    # macOS has not yet indexed it since installation.
    if [[ -n "${LSREGISTER}" && -x "${LSREGISTER}" ]]; then
        "${LSREGISTER}" "${OPENER_APP}" 2>/dev/null || true
    fi
    printf "  %-40s" "public.data (extensionless/unrecognized)"
    if duti -s "${OPENER_BUNDLE_ID}" public.data all 2>/dev/null; then
        echo "✓"; (( PASS++ )) || true
    else
        echo "✗  (failed)"; (( FAIL++ )) || true
    fi
}

# ── Type lists ────────────────────────────────────────────────────────────────

run_extensions() {
    local fn="${1}"
    echo "── Extension mappings ──────────────────────────────────────────────────"
    "${fn}" ".sh   (shell script)"    .sh
    "${fn}" ".txt  (plain text)"     .txt
    "${fn}" ".md   (Markdown)"       .md
    "${fn}" ".c    (C source)"       .c
    "${fn}" ".h    (C/C++ header)"   .h
    "${fn}" ".cpp  (C++ source)"     .cpp
    "${fn}" ".C    (C++ source)"     .C
    "${fn}" ".hpp  (C++ header)"     .hpp
    "${fn}" ".mk   (make fragment)"  .mk
}

run_utis() {
    local fn="${1}"
    echo
    echo "── UTI mappings (override Xcode's system-level claims) ─────────────────"
    # These UTI strings are part of Apple's public UTI hierarchy and have been
    # stable across many macOS versions. If Apple retires or renames one, duti
    # reports success but the handler silently fails to take effect — the script
    # shows ✓ but files still open in the wrong app.
    #
    # To verify a UTI was registered after running --apply, get the actual UTI
    # from a sample file and query duti with it:
    #   mdls -name kMDItemContentType -raw /path/to/file.md
    #   duti -d <uti-from-above>   (should return com.microsoft.VSCode)
    "${fn}" "public.shell-script (.sh)"               public.shell-script
    "${fn}" "public.plain-text (.txt)"                public.plain-text
    "${fn}" "net.daringfireball.markdown (.md)"       net.daringfireball.markdown
    "${fn}" "public.c-source (.c, .C)"           public.c-source
    "${fn}" "public.c-header (.h)"               public.c-header
    "${fn}" "public.c-plus-plus-source (.cpp)"   public.c-plus-plus-source
    "${fn}" "public.c-plus-plus-header (.hpp)"   public.c-plus-plus-header
    "${fn}" "public.make-source (Makefile, .mk)" public.make-source
}

# ── Query mode (default) ──────────────────────────────────────────────────────

if ! ${APPLY}; then
    echo
    echo "Current default handlers  (✓ = already VS Code)"
    echo "Run with --apply to change."
    echo
    run_extensions show_handler
    run_utis show_handler
    show_extensionless
    echo
    exit 0
fi

# ── Apply mode ────────────────────────────────────────────────────────────────

LSREGISTER=$(find_lsregister)

echo
echo "Target: Visual Studio Code (${BUNDLE_ID})"
echo

run_extensions set_handler
run_utis set_handler
set_extensionless

# ── Flush Launch Services database ───────────────────────────────────────────

echo
echo "── Flushing Launch Services database ───────────────────────────────────"
if [[ -x "${LSREGISTER}" ]]; then
    "${LSREGISTER}" -r -domain local -domain system -domain user \
        && echo "  ✓  Launch Services database rebuilt" \
        || echo "  ✗  lsregister failed — handlers were registered; log out/in to refresh Finder's Open With menus"
else
    echo "  ✗  lsregister not found — handlers were registered but Finder's Open With menus"
    echo "     won't reflect the changes until you log out and back in"
fi

# ── Restart Finder so Open With menus reflect the new defaults ───────────────

echo
echo "── Relaunching Finder ───────────────────────────────────────────────────"
if killall Finder 2>/dev/null; then
    echo "  ✓  Finder restarted"
else
    echo "  (Finder not running or could not be killed—non-fatal)"
fi

# ── Summary ──────────────────────────────────────────────────────────────────

echo
echo "Result: ${PASS} succeeded, ${FAIL} failed."
[[ ${FAIL} -gt 0 ]] && echo "Tip: duti -d .cpp  shows the current handler for any extension."
echo
