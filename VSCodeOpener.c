/*
 * VSCodeOpener.c — Launch Services stub that forwards files to VS Code.
 *
 * Registered as the macOS handler for public.data — the UTI assigned to
 * extension-less and otherwise unrecognized files.  When a file is opened
 * through this app, every file-path argument is forwarded to VS Code via:
 *   open -a "Visual Studio Code" <files>
 *
 * A shell-script executable causes macOS to set a launch-disabled flag in
 * the Launch Services database, which prevents the app from being registered
 * as a document handler.  This compiled binary avoids that restriction.
 *
 * Version: 1.1.0 — keep in sync with:
 *   set-vscode-defaults.sh                       VERSION=
 *   set-vscode-ext.sh                            VERSION=
 *   deploy.sh                                    VERSION=
 *   VSCodeOpener.app/Contents/Info.plist         CFBundleVersion + CFBundleShortVersionString
 */

#include <CoreFoundation/CoreFoundation.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define VERSION "1.1.0"

/*
 * Embeds the version string in the binary so it can be found with:
 *   strings VSCodeOpener | grep '@(#)'
 * __attribute__((used)) prevents the compiler from optimising it away.
 */
static const char version_tag[] __attribute__((used)) = "@(#)VSCodeOpener " VERSION;

static void print_version(void) {
  printf("VSCodeOpener %s\n\nVS Code version:\n", VERSION);
  fflush(stdout);
  // Replace this process with: code --version
  execlp("code", "code", "--version", NULL);
  // execlp returns only on failure
  fprintf(stderr, "(note: 'code' not found on PATH — VS Code version unavailable)\n");
}

/*
 * Called by set-vscode-defaults.sh --apply to register as the public.data
 * handler.  LSSetDefaultRoleHandlerForContentType returns paramErr (-50) on
 * macOS 15 for public.data even from the app's own process.  Writing the
 * LSHandlers preference directly to the LaunchServices plist and then
 * running "lsregister -kill -r" is the reliable workaround.
 */
static int register_handler(void) {
  const char *home = getenv("HOME");
  if (!home) {
    fprintf(stderr, "HOME not set\n");
    return EXIT_FAILURE;
  }

  char path[PATH_MAX];
  int n = snprintf(path, sizeof(path),
                   "%s/Library/Preferences/com.apple.LaunchServices/"
                   "com.apple.launchservices.secure.plist",
                   home);
  if (n < 0 || n >= (int)sizeof(path)) {
    fprintf(stderr, "HOME path too long\n");
    return EXIT_FAILURE;
  }

  // Read existing plist, or start with an empty dict
  CFMutableDictionaryRef top = NULL;
  { // fp and buf are not needed after parsing; scope limits their visibility
    FILE *fp = fopen(path, "rb");
    if (fp) {
      fseek(fp, 0, SEEK_END);
      long len = ftell(fp);
      rewind(fp);
      UInt8 *buf = malloc((size_t)len);
      // Cast is safe on macOS: LP64 makes long and size_t both 64-bit, and fread returns at most len bytes.
      if (buf && (long)fread(buf, 1, (size_t)len, fp) == len) {
        CFDataRef raw =
            CFDataCreateWithBytesNoCopy(kCFAllocatorDefault, buf, len, kCFAllocatorMalloc);
        CFPropertyListRef pl = CFPropertyListCreateWithData(
            kCFAllocatorDefault, raw, kCFPropertyListMutableContainersAndLeaves, NULL, NULL);
        CFRelease(raw); // buf freed by kCFAllocatorMalloc
        if (pl && CFGetTypeID(pl) == CFDictionaryGetTypeID())
          top = (CFMutableDictionaryRef)pl;
        else if (pl)
          CFRelease(pl);
      } else {
        free(buf);
      }
      fclose(fp);
    }
  } // fp, buf out of scope
  if (!top) {
    top = CFDictionaryCreateMutable(kCFAllocatorDefault, 0, &kCFTypeDictionaryKeyCallBacks,
                                    &kCFTypeDictionaryValueCallBacks);
    if (!top) {
      fprintf(stderr, "allocation failed\n");
      return EXIT_FAILURE;
    }
  }

  /*
   * LSHandlers, LSHandlerContentType, and LSHandlerRoleAll are undocumented
   * LaunchServices plist keys — not exposed as public constants in any Apple
   * header. Their names and structure were determined by reverse engineering
   * and are used by open-source tools such as duti.
   *
   * Build updated LSHandlers: copy all existing entries except public.data.
   */
  CFStringRef hKey = CFSTR("LSHandlers");
  CFStringRef utiKey = CFSTR("LSHandlerContentType");
  CFStringRef rolKey = CFSTR("LSHandlerRoleAll");
  CFStringRef ourUTI = CFSTR("public.data");
  CFStringRef ourBID = CFSTR("com.local.vscode-opener");

  CFMutableArrayRef handlers = CFArrayCreateMutable(kCFAllocatorDefault, 0, &kCFTypeArrayCallBacks);
  if (!handlers) {
    CFRelease(top);
    fprintf(stderr, "allocation failed\n");
    return EXIT_FAILURE;
  }

  CFArrayRef existing = CFDictionaryGetValue(top, hKey);
  if (existing && CFGetTypeID(existing) == CFArrayGetTypeID()) {
    CFIndex n = CFArrayGetCount(existing);
    for (CFIndex i = 0; i < n; i++) {
      const void *v = CFArrayGetValueAtIndex(existing, i);
      if (CFGetTypeID(v) == CFDictionaryGetTypeID()) {
        CFStringRef u = CFDictionaryGetValue((CFDictionaryRef)v, utiKey);
        if (u && CFEqual(u, ourUTI))
          continue; // drop existing public.data entry
      }
      CFArrayAppendValue(handlers, v);
    }
  }

  const void *ekeys[] = {utiKey, rolKey};
  const void *evals[] = {ourUTI, ourBID};
  CFDictionaryRef entry =
      CFDictionaryCreate(kCFAllocatorDefault, ekeys, evals, 2, &kCFTypeDictionaryKeyCallBacks,
                         &kCFTypeDictionaryValueCallBacks);
  if (!entry) {
    CFRelease(handlers);
    CFRelease(top);
    fprintf(stderr, "allocation failed\n");
    return EXIT_FAILURE;
  }
  CFArrayAppendValue(handlers, entry);
  CFRelease(entry);

  CFDictionarySetValue(top, hKey, handlers);
  CFRelease(handlers);

  // Serialize as binary plist and write back to the file
  CFDataRef out = CFPropertyListCreateData(kCFAllocatorDefault, (CFPropertyListRef)top,
                                           kCFPropertyListBinaryFormat_v1_0, 0, NULL);
  CFRelease(top);
  if (!out) {
    fprintf(stderr, "serialization failed\n");
    return EXIT_FAILURE;
  }

  FILE *fp = fopen(path, "wb");
  int ok = 0;
  if (fp) {
    CFIndex sz = CFDataGetLength(out);
    ok = ((CFIndex)fwrite(CFDataGetBytePtr(out), 1, (size_t)sz, fp) == sz);
    fclose(fp);
  }
  CFRelease(out);

  if (!ok) {
    fprintf(stderr, "write failed — check permissions on:\n  %s\n", path);
    return EXIT_FAILURE;
  }
  printf("registered com.local.vscode-opener as handler for public.data\n");
  return EXIT_SUCCESS;
}

static void print_help(void) {
  printf("VSCodeOpener %s\n"
         "\n"
         "A minimal Launch Services stub that opens files in Visual Studio Code.\n"
         "Registered as the macOS handler for public.data — the UTI assigned to\n"
         "extension-less and otherwise unrecognized files.\n"
         "\n"
         "When a file is opened through this app (e.g. by double-clicking in Finder)\n"
         "each file path is forwarded to VS Code via:\n"
         "  open -a \"Visual Studio Code\" <files>\n"
         "\n"
         "The following options are available when run from the command line only.\n"
         "Finder does not pass them when opening a file:\n"
         "  --version    Print this program's version, then VS Code's version.\n"
         "  --register   Self-register as the default handler for public.data.\n"
         "               Called automatically by deploy.sh; rarely needed manually.\n"
         "  --help       Print this message and exit.\n",
         VERSION);
}

int main(int argc, char *argv[]) {
  // Command-line options — never triggered by Finder or Launch Services
  if (argc >= 2 && strcmp(argv[1], "--version") == 0) {
    print_version();
    return EXIT_SUCCESS;
  }
  if (argc >= 2 && strcmp(argv[1], "--help") == 0) {
    print_help();
    return EXIT_SUCCESS;
  }
  if (argc >= 2 && strcmp(argv[1], "--register") == 0) {
    return register_handler();
  }

  /*
   * Build argument list for: open -a "Visual Studio Code" [files...]
   *
   * Skip -psn_* arguments: macOS passes a Process Serial Number flag
   * (-psn_0_XXXXXX) when launching an app through Launch Services.
   * Forwarding it to open(1) would cause an error.
   */
  char **args = malloc((argc + 3) * sizeof(char *));
  if (!args)
    return EXIT_FAILURE;

  int j = 0;
  args[j++] = "open";
  args[j++] = "-a";
  args[j++] = "Visual Studio Code";

  for (int i = 1; i < argc; i++) {
    if (strncmp(argv[i], "-psn_", 5) != 0)
      args[j++] = argv[i];
  }
  args[j] = NULL;

  execvp("open", args);
  return EXIT_FAILURE; // reached only if execvp fails
}
