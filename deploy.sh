#!/usr/bin/env bash
# deploy.sh
#
# Full install from the repository root:
#   1. Signs VSCodeOpener.app with an ad-hoc signature.
#   2. Copies VSCodeOpener.app to /Applications/.
#   3. Copies set-vscode-defaults.sh and set-vscode-ext.sh to ~/bin/.
#   4. Runs set-vscode-defaults.sh --apply to register all handlers.
#
# Pass --no-apply to skip step 4 (install files only).
#
# Run as your NORMAL user—do NOT use sudo.

set -euo pipefail

VERSION="1.1.0"
# When bumping the version, update it in all five places:
#   set-vscode-defaults.sh                         VERSION=
#   set-vscode-ext.sh                              VERSION=
#   VSCodeOpener.c                                 VERSION define
#   VSCodeOpener.app/Contents/Info.plist           CFBundleVersion + CFBundleShortVersionString

OPENER_APP="VSCodeOpener.app"
INSTALL_DIR="${HOME}/bin"
SKIP_APPLY=false
DEBUG=false

# ── Argument parsing ──────────────────────────────────────────────────────────

for arg in "$@"; do
    case "${arg}" in
        --no-apply)  SKIP_APPLY=true ;;
        --debug)     DEBUG=true ;;
        --version)   echo "$(basename "${0}") ${VERSION}"; exit 0 ;;
        -h|--help)
            cat <<EOF
$(basename "${0}") ${VERSION}

Usage: $(basename "${0}") [--no-apply] [--debug] [-h|--help] [--version]

Signs VSCodeOpener.app, copies it to /Applications/, copies both scripts
to ~/bin/, and runs set-vscode-defaults.sh --apply.

  --no-apply   Install files only; do not run --apply.
  --debug      Pass --debug to set-vscode-defaults.sh --apply.
  --version    Print version and exit.
  -h, --help   Print this message and exit.

Run from the repository root as your normal user, not root.
EOF
            exit 0 ;;
        *)
            echo "Unknown option: ${arg}" >&2
            echo >&2
            echo "Run $(basename "${0}") --help for usage." >&2
            exit 1 ;;
    esac
done

# ── Preflight ────────────────────────────────────────────────────────────────

if [[ ! -d "${OPENER_APP}" ]]; then
    echo "Error: ${OPENER_APP} not found. Run from the repository root." >&2
    exit 1
fi

mkdir -p "${INSTALL_DIR}"

# Warn if ~/bin is not on PATH; scripts will be installed but won't be
# reachable by name until the shell picks up the updated PATH.
case ":${PATH}:" in
    *":${INSTALL_DIR}:"*) ;;
    *)
        echo "Warning: ${INSTALL_DIR} is not on your PATH." >&2
        echo "Update PATH for the shell(s) you use, then open a new terminal." >&2
        echo >&2
        ;;
esac

# All five versioned files must agree before anything is installed.
VERSION_FILES=(
    set-vscode-defaults.sh
    set-vscode-ext.sh
    deploy.sh
    VSCodeOpener.c
    VSCodeOpener.app/Contents/Info.plist
)
unique_versions=$(grep -Eoh '[0-9]+\.[0-9]+\.[0-9]+' "${VERSION_FILES[@]}" \
    | sort -u | wc -l | tr -d ' ')
if [[ "${unique_versions}" -ne 1 ]]; then
    echo "Error: version mismatch across files:" >&2
    for f in "${VERSION_FILES[@]}"; do
        ver=$(grep -Eoh '[0-9]+\.[0-9]+\.[0-9]+' "${f}" | head -1)
        printf "  %-12s  %s\n" "${ver}" "${f}" >&2
    done
    echo >&2
    echo "Update all files to the same version before deploying." >&2
    exit 1
fi

# ── Compile VSCodeOpener ──────────────────────────────────────────────────────

echo
echo "── Compiling VSCodeOpener ───────────────────────────────────────────────"
if ! command -v cc &>/dev/null; then
    echo "  ✗  cc not found. Install Xcode Command Line Tools: xcode-select --install" >&2
    exit 1
fi
if make VSCodeOpener.app/Contents/MacOS/VSCodeOpener; then
    echo "  ✓  Compiled"
else
    echo "  ✗  Compilation failed" >&2
    exit 1
fi

# ── Sign VSCodeOpener.app ─────────────────────────────────────────────────────

echo
echo "── Signing ${OPENER_APP} ────────────────────────────────────────────────"
codesign --deep --force --sign - "${OPENER_APP}"
echo "  ✓  Signed (ad-hoc)"

# ── Install VSCodeOpener.app ──────────────────────────────────────────────────

echo
echo "── Installing ${OPENER_APP} → /Applications/ ───────────────────────────"
rm -rf "/Applications/${OPENER_APP}"
cp -r "${OPENER_APP}" /Applications/
echo "  ✓  Installed to /Applications/"

# ── Install scripts ───────────────────────────────────────────────────────────

echo
echo "── Installing scripts → ${INSTALL_DIR}/ ─────────────────────────────────"
cp set-vscode-defaults.sh set-vscode-ext.sh "${INSTALL_DIR}/"
echo "  ✓  set-vscode-defaults.sh"
echo "  ✓  set-vscode-ext.sh"

# ── Apply handler registrations ───────────────────────────────────────────────

if ! ${SKIP_APPLY}; then
    echo
    if ${DEBUG}; then
        ./set-vscode-defaults.sh --apply --debug
    else
        ./set-vscode-defaults.sh --apply
    fi
fi

echo
echo "Done."
echo
