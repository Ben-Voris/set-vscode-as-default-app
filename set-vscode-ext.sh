#!/usr/bin/env bash
# set-vscode-ext.sh
#
# Shows or sets VS Code as the default opener for a given file extension.
#
# Without --apply: shows the current default handler for the extension.
# With    --apply: registers VS Code as the handler and flushes the
#                  Launch Services database so the change takes effect.
#
# For extensions with no registered UTI (e.g. .xmp), macOS generates a
# dynamic UTI (dyn.xxx). duti cannot set a handler using only the extension
# in this case; it needs the actual UTI. The script finds the UTI automatically
# by locating a sample file via Spotlight, or you can supply one with
# --sample=<path>.
#
# Note: even after setting VS Code as the handler, Finder's "Kind" will show
# "Visual Studio Code.app Document" for extensions with a dynamic UTI. Fixing
# the Kind requires a UTI registered by an app bundle—typically the app that
# owns the format (e.g. Adobe for .xmp).
#
# Requires: duti  →  sudo port install duti
#
# Run as your NORMAL user—do NOT use sudo.

set -euo pipefail

VERSION="1.1.0"
BUNDLE_ID="com.microsoft.VSCode"

APPLY=false
EXT=""
SAMPLE=""

# ── Help ─────────────────────────────────────────────────────────────────────

usage() {
    cat <<EOF
$(basename "${0}") ${VERSION}

Usage: $(basename "${0}") <extension> [--apply] [--sample=<file>] [-h|--help] [--version]

Shows or sets Visual Studio Code (${BUNDLE_ID}) as the default
handler for the given file extension.

The extension may be given with or without a leading dot:
  $(basename "${0}") .xmp
  $(basename "${0}") xmp

Without --apply        Print the current default handler and exit.
  --apply              Register VS Code as the handler and flush Launch Services.
  --sample=<file>      Path to any existing file with the target extension.
                       Required when the extension has no registered UTI and
                       Spotlight cannot find a sample file automatically.
  --version            Print version and exit.
  -h, --help           Print this message and exit.

For extensions with no registered UTI, macOS assigns a dynamic UTI (dyn.xxx).
duti requires the actual UTI to set a handler, so the script looks for a sample
file to obtain it. Supply --sample=<file> to skip the Spotlight search.

Cosmetic limitations for extensions with a dynamic UTI (e.g. .xmp):
  - Finder "Kind" shows "Visual Studio Code.app Document", not a type name.
  - Finder icon shows VS Code's generic ".c" source-file icon, not a type icon.
Both are properties of the UTI declaration and cannot be fixed without either
installing the app that owns the format or creating a stub app bundle.
See the README for details.

Requires duti (sudo port install duti). Run as your normal user, not root.
EOF
}

# ── Argument parsing ──────────────────────────────────────────────────────────

for arg in "$@"; do
    case "${arg}" in
        --apply)      APPLY=true ;;
        --sample=*)   SAMPLE="${arg#--sample=}" ;;
        --version)    echo "$(basename "${0}") ${VERSION}"; exit 0 ;;
        -h|--help)    usage; exit 0 ;;
        -*)
            echo "Unknown option: ${arg}" >&2
            echo >&2
            usage >&2
            exit 1
            ;;
        *)
            if [[ -n "${EXT}" ]]; then
                echo "Error: unexpected argument '${arg}' (extension already set to '${EXT}')" >&2
                echo >&2
                usage >&2
                exit 1
            fi
            EXT="${arg}"
            ;;
    esac
done

if [[ -z "${EXT}" ]]; then
    echo "Error: no extension specified." >&2
    echo >&2
    usage >&2
    exit 1
fi

# Normalize: ensure leading dot
[[ "${EXT}" == .* ]] || EXT=".${EXT}"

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

if [[ -n "${SAMPLE}" && ! -f "${SAMPLE}" ]]; then
    echo "Error: sample file not found: ${SAMPLE}" >&2
    exit 1
fi

# ── Helpers ──────────────────────────────────────────────────────────────────

# find_lsregister — locate lsregister dynamically rather than hardcoding its
# path. Apple has moved this private binary between macOS versions, so we
# search for it rather than assume a fixed location.
#
# Not finding it is non-fatal: the script's primary work — registering the
# handler via duti — has already completed before this is ever called.
# Skipping the flush means Finder's Open With menus won't update immediately,
# but the registration is saved and takes effect after a log out/in.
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

# ── UTI resolution ────────────────────────────────────────────────────────────
#
# duti can set a handler by extension directly only when the extension has a
# registered (non-dynamic) UTI. For dynamic UTIs (dyn.xxx), duti needs the UTI
# itself. resolve_uti sets the global UTI variable to the UTI for a given file.

UTI=""

resolve_uti() {
    local file="${1}"
    local result
    result=$(mdls -name kMDItemContentType -raw "${file}" 2>/dev/null || true)
    if [[ -n "${result}" && "${result}" != "(null)" ]]; then
        UTI="${result}"
    fi
}

find_sample_and_resolve() {
    if [[ -n "${SAMPLE}" ]]; then
        resolve_uti "${SAMPLE}"
        return
    fi
    local found
    # ${EXT} is interpolated into the mdfind query string. This is safe: the
    # argument is not re-evaluated by the shell, so only mdfind's own query
    # language is at risk — a crafted extension could produce an unexpected
    # result but cannot execute arbitrary code.
    found=$(mdfind "kMDItemFSName == '*${EXT}'" 2>/dev/null | head -1 || true)
    if [[ -n "${found}" ]]; then
        resolve_uti "${found}"
    fi
}

# ── Query mode (default) ──────────────────────────────────────────────────────

if ! ${APPLY}; then
    current=$(duti -d "${EXT}" 2>/dev/null || true)

    # duti -d returns nothing for dynamic UTIs; try via the UTI directly
    if [[ -z "${current}" ]]; then
        find_sample_and_resolve
        if [[ -n "${UTI}" ]]; then
            current=$(duti -d "${UTI}" 2>/dev/null || true)
        fi
    fi

    [[ -z "${current}" ]] && current="(none)"

    if [[ "${current}" == "${BUNDLE_ID}" ]]; then
        indicator="✓"
    else
        indicator=" "
    fi

    echo
    echo "  ${indicator} ${EXT}  →  ${current}"
    [[ -n "${UTI}" ]] && echo "    UTI: ${UTI}"
    echo
    [[ "${current}" == "${BUNDLE_ID}" ]] \
        && echo "VS Code is already the default handler." \
        || echo "Run with --apply to set VS Code as the handler."
    echo
    exit 0
fi

# ── Apply mode ────────────────────────────────────────────────────────────────

echo
echo "Setting VS Code (${BUNDLE_ID}) as handler for ${EXT} ..."
echo

# Try by extension first (works when a real UTI is registered for the extension)
if duti -s "${BUNDLE_ID}" "${EXT}" all 2>/dev/null; then
    echo "  ✓  ${EXT}  →  ${BUNDLE_ID}"
else
    # Fall back to setting by UTI (required for dynamic UTIs)
    echo "  Extension ${EXT} has no registered UTI; resolving via sample file ..."
    find_sample_and_resolve

    if [[ -z "${UTI}" ]]; then
        echo >&2
        echo "  ✗  Could not determine UTI for ${EXT}." >&2
        echo "     Spotlight found no indexed file with that extension." >&2
        echo "     Retry with: --sample=/path/to/any/file${EXT}" >&2
        exit 1
    fi

    echo "  UTI: ${UTI}"
    if duti -s "${BUNDLE_ID}" "${UTI}" all 2>/dev/null; then
        echo "  ✓  ${EXT} (via ${UTI})  →  ${BUNDLE_ID}"
    else
        echo "  ✗  Failed to set handler via UTI ${UTI}." >&2
        exit 1
    fi
fi

# ── Flush Launch Services database ───────────────────────────────────────────

LSREGISTER=$(find_lsregister)

echo
echo "── Flushing Launch Services database ───────────────────────────────────"
if [[ -x "${LSREGISTER}" ]]; then
    "${LSREGISTER}" -r -domain local -domain system -domain user \
        && echo "  ✓  Launch Services database rebuilt" \
        || echo "  ✗  lsregister failed — handler was registered; log out/in to refresh Finder's Open With menus"
else
    echo "  ✗  lsregister not found — handler was registered but Finder's Open With menus"
    echo "     won't reflect the change until you log out and back in"
fi

# ── Restart Finder so Open With menus reflect the new default ────────────────

echo
echo "── Relaunching Finder ───────────────────────────────────────────────────"
if killall Finder 2>/dev/null; then
    echo "  ✓  Finder restarted"
else
    echo "  (Finder not running or could not be killed—non-fatal)"
fi

echo
echo "Done."
echo
