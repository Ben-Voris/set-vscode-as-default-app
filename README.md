# Set VS Code as default app

Sets Visual Studio Code as the default application for opening common
source-file types on macOS.

## The problem it solves

macOS identifies file types two ways: by **file extension** (`.c`, `.h`, …)
and by **Uniform Type Identifier** (UTI), a formal type name such as
`public.c-source`. Xcode registers itself as the handler for these UTIs at
the system level, which lets it override extension-based preferences set
through Finder's "Open With → Change All…" dialog. The result: even after
you tell Finder to open `.c` files with VS Code, Xcode can still win.

`set-vscode-defaults.sh` registers VS Code by **both** extension and UTI,
then flushes the Launch Services cache so the change takes effect immediately.

## File types covered

| Extension / filename                    | UTI                              |
|-----------------------------------------|----------------------------------|
| `.sh`                                   | `public.shell-script`            |
| `.txt`                                  | `public.plain-text`              |
| `.md`                                   | `net.daringfireball.markdown`    |
| `.c`, `.C`                              | `public.c-source`                |
| `.h`                                    | `public.c-header`                |
| `.cpp`, `.cp`, `.cxx`, `.cc`, `.c++`    | `public.c-plus-plus-source`      |
| `.hpp`                                  | `public.c-plus-plus-header`      |
| `.mk`, `.mak`, `Makefile`               | `public.make-source`             |

The extensions beyond the primary ones are uncommon but real:

- **`.cp`** is a legacy C++ extension from classic Mac OS / early Xcode.
  `.cxx`, `.cc`, and `.c++` are alternative C++ conventions used on Linux
  and older toolchains.
- **`.mak`** is used mainly on Windows (Visual Studio generates `.mak` files)
  and is uncommon on macOS.
- **`Makefile`** (no extension) is identified through the `public.make-source`
  UTI, which macOS maps to that exact filename.

## Extension-less files

macOS assigns the UTI `public.data` to files it cannot otherwise identify —
including most extension-less files. VS Code's `Info.plist` does not declare
support for `public.data`, so Launch Services rejects any attempt to register
VS Code as its handler (error -50).

The workaround is **VSCodeOpener.app**, a minimal stub app included in this
repo. It declares `public.data` in its own `Info.plist`, satisfying Launch
Services. When macOS opens a file through it, the stub immediately passes the
file to VS Code and exits. The stub has `LSUIElement = true` so it never
appears in the Dock.

The stub's executable (`VSCodeOpener.app/Contents/MacOS/VSCodeOpener`) is a
compiled C binary built from `VSCodeOpener.c`. A shell-script executable was
tried first, but macOS sets a `launch-disabled` flag on app bundles whose
executable is a shell script, which prevents Launch Services from honoring the
handler registration. A compiled binary does not trigger this restriction.
`deploy.sh` compiles the binary automatically before signing and installing.

### Setup

`deploy.sh` handles all of the steps below automatically (see
[Deploy](#deploy)). To install manually:

1. Copy the stub to `/Applications`:

   ```shell
   cp -r VSCodeOpener.app /Applications/
   ```

2. macOS may show a one-time "Apple cannot verify this app" warning the first
   time the stub runs. Allow it in **System Settings → Privacy & Security**,
   or avoid the prompt entirely by self-signing before copying:

   ```shell
   codesign --deep --force --sign - VSCodeOpener.app
   cp -r VSCodeOpener.app /Applications/
   ```

3. Run `set-vscode-defaults.sh --apply` as usual. It detects VSCodeOpener in
   `/Applications`, registers it with Launch Services, and sets it as the
   handler for `public.data`.

If VSCodeOpener is not in `/Applications`, the extension-less section is skipped
and all other types are registered normally.

### Re-signing after updates

Re-signing is only needed when files *inside* `VSCodeOpener.app/Contents/`
change — the stub script (`Contents/MacOS/VSCodeOpener`) or the plist
(`Contents/Info.plist`). **Every version bump touches `Info.plist`**, so
re-signing is required after every version bump.

`deploy.sh` handles re-signing automatically — after committing and bumping
the version, just run `./deploy.sh`. To re-sign without re-applying handler
registrations:

```shell
./deploy.sh --no-apply
```

Changes to `set-vscode-defaults.sh` or `set-vscode-ext.sh` do not touch the
app bundle, so no re-signing is needed for those.

`_CodeSignature/` is listed in `.gitignore`; the signature is a local artifact
and is not committed to the repository.

## How macOS identifies file types without an extension

macOS combines several signals to determine a file's type when there is no
extension:

1. **Content sniffing** — reads the first bytes of the file and looks for
   known magic-byte signatures, or scans for text-like content. The `file(1)`
   command (available on macOS; it is BSD) does the same thing and is a quick
   way to see what the OS infers.
2. **Extended attributes** — classic Mac OS stored a creator code and type
   code in the resource fork; these can still be present as a
   `com.apple.FinderInfo` extended attribute on the file.
3. **Spotlight metadata** — after indexing, Spotlight records the assigned UTI.
   Run the following command to see exactly which UTI macOS assigned to a file
   and confirm whether it qualifies as `public.plain-text`:

   ```shell
   mdls -name kMDItemContentType /path/to/file
   ```

   `mdls` (without `-name`) shows all Spotlight metadata for the file.

For a plain-text file with no extension, macOS content-sniffs it and typically
assigns `public.plain-text`, which sits in the hierarchy:
`public.plain-text` → `public.text` → `public.content` → `public.data`.
TextEdit is the default handler for `public.plain-text`.

`public.plain-text` is already included in `set-vscode-defaults.sh`, so
extension-less files that macOS identifies as plain text will open in VS Code.
The main side effect is that `.txt` files also use `public.plain-text` and
will switch from TextEdit to VS Code.

## Prerequisites

Install [`duti`](https://github.com/moretension/duti), a command-line tool
for setting default application handlers:

```shell
sudo port install duti
```

Run the scripts as your **normal user**—do not use `sudo`.

## App bundle identifier (BUNDLE_ID)

Both scripts hardcode `BUNDLE_ID="com.microsoft.VSCode"`. This is the unique
identifier Apple assigns to every app, declared in the app's
`Contents/Info.plist` inside the `.app` bundle. `duti` uses it to register
the handler.

To use a different app instead of VS Code, find its bundle ID with any of
these commands (substitute the app name as it appears in `/Applications`):

```shell
mdls -name kMDItemCFBundleIdentifier /Applications/Visual\ Studio\ Code.app
osascript -e 'id of app "Visual Studio Code"'
defaults read /Applications/Visual\ Studio\ Code.app/Contents/Info.plist CFBundleIdentifier
```

All three return `com.microsoft.VSCode`. Then replace the `BUNDLE_ID` value
near the top of either script.

## Deploy

`deploy.sh` handles the full installation in one step: signs
`VSCodeOpener.app`, copies it to `/Applications/`, copies both scripts to
`~/bin/`, and runs `set-vscode-defaults.sh --apply`:

```shell
./deploy.sh
```

`~/bin/` is created automatically if it does not exist. If it is not on your
`PATH`, a warning is printed and the scripts are installed anyway.

Pass `--no-apply` to install files without changing any handler registrations:

```shell
./deploy.sh --no-apply
```

`deploy.sh` checks that all five versioned files agree on the version number
before installing anything, so a forgotten version bump is caught early.

### Example output

A successful `./deploy.sh` run produces output like this:

```text
── Signing VSCodeOpener.app ─────────────────────────────────────────────
VSCodeOpener.app: replacing existing signature
  ✓  Signed (ad-hoc)

── Installing VSCodeOpener.app → /Applications/ ─────────────────────────
  ✓  Copied to /Applications/

── Installing scripts → ~/bin/ ──────────────────────────────────────────
  ✓  set-vscode-defaults.sh
  ✓  set-vscode-ext.sh


Target: Visual Studio Code (com.microsoft.VSCode)

── Extension mappings ───────────────────────────────────────────────────
  .sh   (shell script)                    ✓
  .txt  (plain text)                      ✓
  .md   (Markdown)                        ✓
  .c    (C source)                        ✓
  .h    (C/C++ header)                    ✓
  .cpp  (C++ source)                      ✓
  .C    (C++ source)                      ✓
  .hpp  (C++ header)                      ✓
  .mk   (make fragment)                   ✓

── UTI mappings (override Xcode's system-level claims) ──────────────────
  public.shell-script (.sh)               ✓
  public.plain-text (.txt)                ✓
  net.daringfireball.markdown (.md)       ✓
  public.c-source (.c, .C)                ✓
  public.c-header (.h)                    ✓
  public.c-plus-plus-source (.cpp)        ✓
  public.c-plus-plus-header (.hpp)        ✓
  public.make-source (Makefile, .mk)      ✓

── Flushing Launch Services database ────────────────────────────────────
  ✓  Launch Services database rebuilt

── Extensionless files (via VSCodeOpener) ───────────────────────────────
  public.data (extensionless/unrecognized)✓

── Relaunching Finder ───────────────────────────────────────────────────
  ✓  Finder restarted

Result: 18 succeeded, 0 failed.

Done.
```

"VSCodeOpener.app: replacing existing signature" is normal `codesign` output
when an existing signature is being replaced. It is not an error.

### Manual install

To install pieces individually without `deploy.sh`, copy the scripts to
`~/bin/`:

```shell
cp set-vscode-defaults.sh set-vscode-ext.sh ~/bin/
```

For `VSCodeOpener.app`, follow the steps in
[Extension-less files](#extension-less-files).

## Usage: `set-vscode-defaults.sh`

### Show current handlers

Running the script without options prints the current default handler for
each type and exits without making any changes. A `✓` indicates the type is
already mapped to VS Code.

```shell
./set-vscode-defaults.sh
```

### Apply changes

Pass `--apply` to register VS Code as the handler, flush the Launch Services
database, and restart Finder:

```shell
./set-vscode-defaults.sh --apply
```

### Help

```shell
./set-vscode-defaults.sh -h
./set-vscode-defaults.sh --help
```

## Setting VS Code as the handler for an arbitrary extension

`set-vscode-ext.sh` is a companion script for one-off extensions not in the
list above. It takes a single extension and follows the same query/apply
pattern:

```shell
# Show the current handler
./set-vscode-ext.sh .xmp

# Set VS Code as the handler
./set-vscode-ext.sh .xmp --apply
```

The extension may be given with or without a leading dot.

For extensions with no registered UTI (such as `.xmp` without Adobe software),
`duti` cannot set the handler using the extension alone — it needs the actual
UTI. The script finds this automatically by locating a sample file via
Spotlight. If Spotlight has not indexed any file with that extension, supply
one explicitly:

```shell
./set-vscode-ext.sh .xmp --sample=/path/to/file.xmp --apply
```

### Limitations for extensions with no registered UTI

For extensions with no registered UTI (dynamic UTI, `dyn.xxx`), two cosmetic
issues remain even after the handler is set correctly:

**Finder "Kind":** Finder shows "Visual Studio Code.app Document" rather than
a descriptive type name like "XMP Metadata".

**Finder icon:** Finder shows VS Code's generic source-file icon (the one
with ".c" on it) rather than an icon specific to the file type. VS Code uses
this as its fallback icon for unrecognized types it handles.

Both issues share the same root cause: they are properties of the UTI
declaration, and without a properly registered UTI there is nowhere to declare
them. Fixing either requires one of:

- **Install the owning app** (e.g. Adobe software registers `com.adobe.xmp`,
  which includes a proper name and icon).
- **Create a stub app bundle** that declares the UTI with a name and icon,
  then register it with `lsregister`. This is a more complex project but would
  fix both issues at once without installing unrelated software.
- **Per-file custom icon** (Finder only): Get Info on a file → click the icon
  in the top-left corner → paste a replacement image. Stored in the file's
  extended attributes; affects only that one file.

## What `--apply` does

1. Calls `duti -s com.microsoft.VSCode <key> all` for each extension and UTI.
2. If `VSCodeOpener.app` is present in `/Applications`, registers it with Launch
   Services and calls `duti -s com.local.vscode-opener public.data all` to handle
   extension-less files.
3. Locates `lsregister` at runtime and runs it with `-r -domain local -domain system -domain user`
   to rebuild the Launch Services database, clearing any cached Xcode registrations.
4. Restarts Finder so "Open With" context menus reflect the new defaults.

### About `lsregister`

`lsregister` is a private Apple command-line tool embedded inside the CoreServices
framework. It manages the Launch Services database — the system table macOS consults
when deciding which application opens a given file type.

The scripts locate it at runtime by searching inside the CoreServices framework tree.
Apple has moved the binary between macOS versions, so the path is not hardcoded.
`lsregister` is not on `PATH` and is not a public API.

**If `lsregister` cannot be found or fails**, the scripts report this and continue.
This is non-fatal because the `duti` registrations in step 1 are already saved to disk
by the time `lsregister` runs. Skipping the flush means Finder's "Open With" menus may
not immediately reflect the changes — but the registrations are in place and take full
effect the next time you log out and back in.

## If you're new to Apple development

`VSCodeOpener.c` uses two Apple C frameworks that have no direct Linux
equivalents. This section is a quick orientation.

### CoreFoundation

CoreFoundation is Apple's C-level framework for fundamental data types:
strings, arrays, dictionaries, dates, and so on. It predates Objective-C
Foundation and is a plain C API, which is why it can be used in
`VSCodeOpener.c` without pulling in Objective-C or Swift.

The key mental model:

- Every CoreFoundation type is a pointer (`CFStringRef`, `CFDictionaryRef`,
  `CFArrayRef`, …). The `Ref` suffix is Apple's convention for a pointer to
  a reference-counted heap object — analogous to a pointer to a
  reference-counted struct in C.
- Memory is managed with `CFRetain` and `CFRelease`. `CFRelease` is
  roughly analogous to `free`, but for reference-counted objects. Functions
  whose names include `Create` or `Copy` return an object you own and must
  release. Functions whose names include `Get` return an object you do not
  own and must not release.
- `CFSTR("some string")` is a macro that creates a `CFStringRef` constant
  at compile time with no heap allocation. It is the CoreFoundation
  equivalent of a `const char *` string literal.
- `kCFAllocatorDefault` is the standard heap allocator, passed to creation
  functions that need one.

Apple's [CoreFoundation documentation](https://developer.apple.com/documentation/corefoundation)
covers all of the CF types used here.

### Property lists

A property list (plist) is Apple's general-purpose serialization format,
roughly analogous to JSON. It can represent dictionaries, arrays, strings,
numbers, booleans, and raw data, all arbitrarily nested. Plists can be
stored as XML or as a compact binary format; the LaunchServices preferences
file (`com.apple.launchservices.secure.plist`) uses the binary format.

`VSCodeOpener --register` reads that plist into a `CFMutableDictionaryRef`
(the top-level object in the file), updates the `LSHandlers` array inside
it, and writes the modified dictionary back to disk as binary plist.

Apple's [CFPropertyList documentation](https://developer.apple.com/documentation/corefoundation/cfpropertylist)
covers the serialization API used in `VSCodeOpener.c`.

## Versioning

The version number must be kept in sync across these files:

| File | Where |
| ---- | ----- |
| `set-vscode-defaults.sh` | `VERSION=` near the top |
| `set-vscode-ext.sh` | `VERSION=` near the top |
| `deploy.sh` | `VERSION=` near the top |
| `VSCodeOpener.c` | `VERSION` define near the top |
| `VSCodeOpener.app/Contents/Info.plist` | `CFBundleVersion` and `CFBundleShortVersionString` |

`VSCodeOpener.app` is a stub launcher described in
[Extension-less files](#extension-less-files).

`set-vscode-defaults.sh` has a comment next to its `VERSION=` line listing the
other locations as a reminder.

Because `Info.plist` is one of these files, **every version bump requires
re-signing and redeploying VSCodeOpener.app**. See
[Re-signing after updates](#re-signing-after-updates).

### Check that all files agree

```bash
grep -Eoh '[0-9]+\.[0-9]+\.[0-9]+' \
    set-vscode-defaults.sh \
    set-vscode-ext.sh \
    deploy.sh \
    VSCodeOpener.c \
    VSCodeOpener.app/Contents/Info.plist | sort -u
```

One line of output means all files agree. More than one means they have drifted.

### Update all files at once

BSD sed (macOS) and GNU sed (e.g. MacPorts) use different syntax for in-place
editing. If you are not sure which `sed` your shell is using, run:

```bash
sed --version
```

GNU sed prints a block beginning with `sed (GNU sed)`. BSD sed rejects the
flag with `sed: illegal option -- -`.

**BSD sed** — requires the backup suffix as a separate argument after `-i`;
an empty string means edit in-place with no backup:

```bash
OLD="1.1.0" NEW="1.2.0"
/usr/bin/sed -i '' "s/${OLD}/${NEW}/g" \
    set-vscode-defaults.sh \
    set-vscode-ext.sh \
    deploy.sh \
    VSCodeOpener.c \
    VSCodeOpener.app/Contents/Info.plist
```

**GNU sed** — `-i` alone means in-place with no backup; passing `''` as a
separate argument causes GNU sed to treat it as a filename, which fails:

```bash
OLD="1.1.0" NEW="1.2.0"
gsed -i "s/${OLD}/${NEW}/g" \
    set-vscode-defaults.sh \
    set-vscode-ext.sh \
    deploy.sh \
    VSCodeOpener.c \
    VSCodeOpener.app/Contents/Info.plist
```

**Auto-detect** — if you are not sure which `sed` is active, this detects it
at runtime:

```bash
OLD="1.1.0" NEW="1.2.0"
FILES=(set-vscode-defaults.sh set-vscode-ext.sh deploy.sh \
    VSCodeOpener.c \
    VSCodeOpener.app/Contents/Info.plist)
if sed --version 2>/dev/null | grep -q "GNU"; then
    sed -i "s/${OLD}/${NEW}/g" "${FILES[@]}"
else
    sed -i '' "s/${OLD}/${NEW}/g" "${FILES[@]}"
fi
```

Run the check command after any of the above to verify.

## Change log

### v1.1.0

- Added `VSCodeOpener.app`, a minimal stub app that declares `public.data`
  support and passes files straight to VS Code. This enables extension-less
  files to open in VS Code — previously impossible because VS Code's own
  `Info.plist` does not declare `public.data`, causing Launch Services to
  reject the handler registration.
- `set-vscode-defaults.sh` now detects `VSCodeOpener.app` in `/Applications`
  and registers it as the `public.data` handler when running `--apply`.
  If the stub is absent the section is skipped and all other types are
  registered normally.

### v1.0.1

- `lsregister` is now located at runtime by searching the CoreServices
  framework tree rather than using a hardcoded path, which has changed
  between macOS versions. Failure to find it remains non-fatal.
- VS Code preflight check now falls back to `/Applications/Visual Studio
  Code.app` if Spotlight hasn't indexed it yet.
- UTI list in `set-vscode-defaults.sh` now documents the silent failure
  mode and how to verify registration with `mdls` and `duti -d`.
- `${fn}` quoted in indirect function calls in `set-vscode-defaults.sh`.
- `${EXT}` interpolation into the `mdfind` query in `set-vscode-ext.sh`
  now has a comment explaining why it is safe.

### v1.0.0

- `set-vscode-defaults.sh`: registers VS Code as the default handler for
  `.sh`, `.txt`, `.md`, `.c`, `.C`, `.h`, `.cpp`, `.hpp`, `.mk`, `Makefile`,
  and any file macOS classifies as `public.data` (extension-less or
  unrecognized). Registers by both file extension and UTI to override
  Xcode's system-level UTI claims.
- `set-vscode-ext.sh`: companion script to register VS Code as the handler
  for a single arbitrary extension. Automatically resolves dynamic UTIs
  (`dyn.xxx`) via Spotlight or a user-supplied sample file (`--sample=`).
