// The probe scans these images on disk. It never runs the sample applications.
#include <dlfcn.h>
#include <stdio.h>

#if defined(CEF_APPLICATION)
#import <AppKit/AppKit.h>
@protocol CrAppProtocol <NSObject>
- (BOOL)isHandlingSendEvent;
@end
@protocol CrAppControlProtocol <CrAppProtocol>
- (void)setHandlingSendEvent:(BOOL)handling;
@end
@protocol CefAppProtocol <CrAppControlProtocol>
@end
@interface ProbeApplication : NSApplication <CefAppProtocol>
@property (getter=isHandlingSendEvent) BOOL handlingSendEvent;
@end
@implementation ProbeApplication
@end

const char *frameworkPath(const char *directory, const char *image) {
    static char path[256];
    snprintf(path, sizeof(path), "%s/%s", directory, image);
    return path;
}
#elif defined(ENGINE)
#ifndef CHROME_VERSION
#define CHROME_VERSION "152.0.7977.65"
#endif
__attribute__((used)) static const char ua[] = "ua Electron/" VERSION " Chrome/" CHROME_VERSION;
int ElectronMain(void) { return 1; }
int ChromeMain(void) { return 2; }
int Other(void) { return 3; }
#ifndef CEF_RESULT
#define CEF_RESULT 152
#endif
int cef_initialize(void) { return CEF_RESULT; }
int cef_execute_process(void) { return 2; }
void cef_shutdown(void) {}
void cef_run_message_loop(void) {}
#elif defined(NOTES_PLUGIN)
#if defined(NOTES_ENTRY) || defined(NOTES_IMPORT)
#ifndef VERSION
#define VERSION "41.4.1"
#endif
__attribute__((used)) static const char ua[] = "ua Electron/" VERSION;
#ifdef NOTES_IMPORT
extern int ElectronMain(void);
int Forward(void) { return ElectronMain(); }
#else
int ElectronMain(void) { return 38; }
#endif
#endif
#ifndef OMIT_NOTES
int ShowNotes(void) { return 27; }
#endif
#elif defined(OTHER_PLUGIN)
int Other(void) { return 27; }
#elif defined(WEAK_ENTRY)
extern int ElectronMain(void) __attribute__((weak_import));
extern int ShowNotes(void);
int main(void) { return ElectronMain ? ElectronMain() : ShowNotes(); }
#elif defined(LAZY_OPEN) || defined(UNKNOWN_TEST)
#define ENGINE_PATH "../Frameworks/Renamed.framework/Renamed"
#define NOTES_PATH "../Frameworks/libUnrelated.dylib"
#ifdef LAZY_OPEN
#ifdef FRONT_HELPER
__attribute__((noinline, used))
#else
__attribute__((always_inline))
#endif
static int openEditor(void) {
    void *engine = dlopen(ENGINE_PATH, RTLD_LAZY);
    if (!engine) return 4;
    int (*entry)(void) = dlsym(engine, "ElectronMain");
    return entry ? entry() : 6;
}
int main(void) {
    void *plugin = dlopen(NOTES_PATH, RTLD_LAZY);
    if (!plugin) return 4;
    int (*notes)(void) = dlsym(plugin, "ShowNotes");
    return notes ? notes() : openEditor();
}
#else
int main(void) {
#ifdef __x86_64__
    void *engine = dlopen(ENGINE_PATH, RTLD_LAZY);
    int (*entry)(void) = dlsym(engine, "ShowNotes");
    if (!entry) entry = dlsym(engine, "ElectronMain");
#else
    void *engine = dlopen(ENGINE_PATH, RTLD_LAZY);
    void *plugin = dlopen(NOTES_PATH, RTLD_LAZY);
    int (*notes)(void) = dlsym(plugin, "ShowNotes");
    int (*entry)(void) = NULL;
    if (!notes && engine) entry = dlsym(engine, "ElectronMain");
    puts("done");
    if (notes) return notes();
#endif
    return entry ? entry() : 6;
}
#endif
#elif defined(ELECTRON_ONLY)
__attribute__((used)) static const char ua[] = "ua Electron/41.4.1";
int ElectronMain(void) { return 38; }
#elif defined(RESOLVED_PATH) || defined(STRING_PATH) || defined(POSITION_PATH)
#include <stdlib.h>
#ifdef STRING_PATH
#include <string>
#ifdef STRING_LAYOUT
static_assert(sizeof(std::string) == 24, "arm64 libc++ string layout");
extern "C" int loadString(const std::string *);
#endif
#endif
#define FRAMEWORK "../Frameworks/Renamed.framework/Renamed"
#ifdef ACTIVE_PLUGIN
#define TARGET FRAMEWORK
#else
#define TARGET "../Frameworks/libUnrelated.dylib"
#endif
// Keep a valid, independent framework path in __const in both launchers.
static const char display[] __attribute__((used,section("__TEXT,__const"))) = FRAMEWORK;
#ifdef POSITION_PATH
#include <libgen.h>
#include <mach-o/dyld.h>
#include <string.h>
static const char component[] __attribute__((used,section("__TEXT,__const"))) = TARGET;
__attribute__((noinline,noreturn)) static void failure(const char *step) {
    fprintf(stderr, "Failure executing %s\n", step);
    exit(2);
}
#endif
int main(int argc, char **argv) {
    puts(display);
#ifdef STRING_PATH
    std::string target(argc > 1 ? argv[1] : TARGET);
#ifdef STRING_LAYOUT
    return loadString(&target);
#else
    void *lib = dlopen(target.c_str(), RTLD_LAZY);
#endif
#else
#ifdef POSITION_PATH
    uint32_t size = 0;
    _NSGetExecutablePath(NULL, &size);
    char *executable = malloc(size);
    if (_NSGetExecutablePath(executable, &size)) failure("get");
    char *parent = dirname(executable);
    if (!parent) failure("dir");
    size_t length = strlen(parent) + sizeof(component) + 1;
    char *buffer = malloc(length);
    snprintf(buffer, length, "%s/%s", parent, component);
    char *target = realpath(buffer, NULL);
    if (!target) failure("resolve");
#else
    char *target = realpath(TARGET, NULL);
#endif
    void *lib = dlopen(target, RTLD_LAZY);
    free(target);
#endif
#ifndef STRING_LAYOUT
    if (!lib) return 4;
    typedef int (*Entry)(void);
    Entry entry = (Entry)dlsym(lib, "ElectronMain");
    if (entry) return entry();
    Entry notes = (Entry)dlsym(lib, "ShowNotes");
    return notes ? notes() : 6;
#endif
}
#elif defined(COMMANDS)
// The same spelling as the system lookup, imported from a different library.
void *dlsym(void *handle, const char *command) { return NULL; }
#elif defined(COPIED_PATH)
#define PLUGIN "@executable_path/../Frameworks/Renamed.framework/Renamed"
#define SYSTEM "/usr/lib/libSystem.B.dylib"
int main(void) {
    char path[256];
#ifdef ACTIVE_PLUGIN
    puts(SYSTEM);
    snprintf(path, sizeof(path), "%s", PLUGIN);
#else
    puts(PLUGIN);
    snprintf(path, sizeof(path), "%s", SYSTEM);
#endif
    void *lib = dlopen(path, RTLD_LAZY);
    if (!lib) return 4;
    int (*entry)(void) = dlsym(lib, "ElectronMain");
    printf("executed %d\n", entry ? entry() : 0);
}
#elif defined(SYSTEM_ONLY)
int main(void) {
    puts("@executable_path/../Frameworks/Renamed.framework/Renamed");
    void *system = dlopen("/usr/lib/libSystem.B.dylib", RTLD_LAZY);
    if (!system) return 4;
    void *entry = dlsym(system, "ElectronMain");
    printf("lookup=%d\n", entry != NULL);
}
#elif defined(TWO_ENGINES)
extern int ChromeMain(void);
int main(void) {
    void *a = dlopen("@executable_path/../Frameworks/Browser Framework.framework/Browser Framework", RTLD_LAZY);
    int (*first)(void) = a ? dlsym(a, "ElectronMain") : 0;
    void *b = dlopen("@executable_path/../Frameworks/Renamed.framework/Renamed", RTLD_LAZY);
    int (*second)(void) = b ? dlsym(b, "ElectronMain") : 0;
    if (!first || !second) return 4;
    printf("entries=%d,%d,%d\n", ChromeMain(), first(), second());
}
#elif defined(LOCAL_SYMBOLS)
int main(void) {
    void *lib = dlopen("@executable_path/../Frameworks/Renamed.framework/Renamed", RTLD_LAZY);
    if (!lib) return 4;
    int (*run)(void) = dlsym(lib, "ElectronMain");
    printf("lookup=%d\n", run ? run() : 0);
}
#elif defined(HANDLE_PAIR)
int main(void) {
    void *a = dlopen("@executable_path/../Frameworks/Renamed.framework/Renamed", RTLD_LAZY);
    void *b = dlopen("@executable_path/../Frameworks/libUnrelated.dylib", RTLD_LAZY);
    if (!a || !b) return 4;
#ifdef NAMED_HANDLE
    int (*entry)(void) = dlsym(a, "ElectronMain");
    int (*notes)(void) = dlsym(b, "ShowNotes");
#else
    int (*entry)(void) = dlsym(b, "ElectronMain");
    int (*notes)(void) = dlsym(a, "ShowNotes");
#endif
    if (!notes) return 6;
    printf("executed %d\n", entry ? entry() : notes());
}
#elif defined(NOTES_PATH)
int main(void) {
    puts("@executable_path/../Frameworks/Renamed.framework/Renamed");
    void *lib = dlopen("@executable_path/../Frameworks/Notes.framework/Notes", RTLD_LAZY);
    int (*entry)(void) = lib ? dlsym(lib, "ElectronMain") : 0;
    if (!entry && lib) entry = dlsym(lib, "ShowNotes");
    return entry ? entry() : 0;
}
#elif defined(NOTES_LOADER)
int main(void) {
    puts("ElectronMain");
    void *lib = dlopen("@executable_path/../Frameworks/Renamed.framework/Renamed", RTLD_LAZY);
#ifdef LOOKUP_ELECTRON
    int (*entry)(void) = lib ? dlsym(lib, "ElectronMain") : 0;
#else
    int (*entry)(void) = lib ? dlsym(lib, "ShowNotes") : 0;
#endif
    return entry ? entry() : 0;
}
#elif defined(PARTIAL_CEF)
__attribute__((used)) static const char ua[] = "ua Chrome/151.0.9000.12";
int cef_initialize(void) { return 151; }
#elif defined(CHROME_ONLY)
#ifndef TOKENLESS
__attribute__((used)) static const char ua[] = "ua Chrome/154.0.8500.21";
#endif
int ChromeMain(void) { return 154; }
#elif defined(UNRELATED)
int ElectronMain(void) { return 0; }
#elif defined(ChromeReference) || defined(CefReference) || defined(ChromeLoader) || \
      defined(CefLoader) || defined(CefWrong) || defined(CefSplit)
#ifdef LINKED_CHROME
extern int ChromeMain(void);
#endif
#define CEF_IMAGE "Chromium Embedded Framework.framework/Chromium Embedded Framework"
#ifdef ChromeLoader
// The path can follow arbitrary non-string data in __const.
#define CHROME_IMAGE "../Frameworks/Browser Framework.framework/Browser Framework"
static const struct {
    unsigned char prefix;
    char path[sizeof(CHROME_IMAGE)];
} chrome __attribute__((used,section("__TEXT,__const"))) = {0xf7, CHROME_IMAGE};
#elif defined(CefSplit)
// CefScopedLibraryLoader joins these two constants at runtime.
#ifdef PRIVATE_CEF
#define CEF_DIRECTORY "../PrivateFrameworks"
#else
#define CEF_DIRECTORY "../Frameworks"
#endif
#ifdef PREFIXED_ROOT
static const struct {
    unsigned char prefix;
    char active[sizeof(CEF_DIRECTORY)];
#ifdef UNUSED_ROOT
    char unused[sizeof("../Frameworks")];
#endif
    char image[sizeof(CEF_IMAGE)];
} parts __attribute__((used,section("__TEXT,__const"))) = {
#ifdef PRINTABLE
    0x41,
#else
    0xf7,
#endif
    CEF_DIRECTORY,
#ifdef UNUSED_ROOT
    "../Frameworks",
#endif
    CEF_IMAGE
};
#else
static const char directory[] __attribute__((used,section("__TEXT,__const"))) = CEF_DIRECTORY;
#ifdef AMBIGUOUS_CEF
static const char alternate[] __attribute__((used,section("__TEXT,__const"))) = "../PrivateFrameworks";
#endif
static const char image[] __attribute__((used,section("__TEXT,__const"))) = CEF_IMAGE;
#endif
#endif
int main(int argc, char **argv) {
#ifdef ChromeLoader
#ifdef NOISY
    puts("ElectronMain");
#endif
    void *lib = dlopen(chrome.path, RTLD_LAZY);
#ifdef BOTH_QUERIES
    if (!lib) return 4;
    int (*electron)(void) = dlsym(lib, "ElectronMain");
    int (*chromeMain)(void) = dlsym(lib, "ChromeMain");
    if (!electron || !chromeMain) return 6;
    return electron() + chromeMain();
#elif defined(DUAL_LOOKUP)
    int (*entry)(void) = lib ? dlsym(lib, "ElectronMain") : 0;
#ifdef LINKED_CHROME
    return entry ? ChromeMain() : 0;
#else
    if (!entry && lib) entry = dlsym(lib, "ChromeMain");
    return entry ? entry() : 0;
#endif
#else
    return lib && dlsym(lib, "ChromeMain") != NULL;
#endif
#elif defined(CefLoader) || defined(CefWrong) || defined(CefSplit)
#ifdef CefSplit
#ifdef CHROME_FALLBACK
    puts(directory);
    puts(image);
    char path[256];
#ifdef PRINTED_CEF
    if (argc < 2) return 5;
    snprintf(path, sizeof(path), "%s", argv[1]);
#else
    snprintf(path, sizeof(path), "%s/%s", directory, image);
#endif
#elif defined(PREFIXED_ROOT)
    char path[sizeof(parts.active) + sizeof(parts.image)];
    snprintf(path, sizeof(path), "%s/%s", parts.active, parts.image);
#else
#ifdef PRIVATE_CEF
    puts("../Frameworks");
#endif
#ifdef AMBIGUOUS_CEF
    char path[sizeof(alternate) + sizeof(image)];
    snprintf(path, sizeof(path), "%s/%s", argc > 1 ? alternate : directory, image);
#else
    char path[sizeof(directory) + sizeof(image)];
    snprintf(path, sizeof(path), "%s/%s", directory, image);
#endif
#endif
#elif defined(CefWrong)
    const char *path = "../Other/" CEF_IMAGE;
#else
    const char *path = "../Frameworks/" CEF_IMAGE;
#endif
    void *lib = dlopen(path, RTLD_LAZY);
#ifdef CEF_NOTES
    puts("cef_initialize");
    puts("cef_execute_process");
    puts("cef_shutdown");
    return lib && dlsym(lib, "Other") != NULL;
#elif defined(PRINTABLE)
    int (*start)(void) = lib ? dlsym(lib, "cef_initialize") : 0;
    if (!start || !dlsym(lib, "cef_shutdown") || !dlsym(lib, "cef_execute_process")) return 7;
    printf("executed %d\n", start());
#elif defined(CHROME_FALLBACK)
    if (!lib) return 3;
    int (*start)(void) = dlsym(lib, "cef_initialize");
    if (!start || !dlsym(lib, "cef_execute_process") || !dlsym(lib, "cef_shutdown")) {
#ifdef PRINTED_CEF
        start = dlsym(lib, "ShowNotes");
#else
        start = dlsym(lib, "ChromeMain");
#endif
    }
#ifdef CefSplit
    return start ? start() : 6;
#else
    if (!start) return 3;
    printf("executed %d\n", start());
#endif
#else
    return lib && dlsym(lib, "cef_initialize") && dlsym(lib, "cef_execute_process") && dlsym(lib, "cef_shutdown");
#endif
#else
    void *lib = dlopen(NULL, RTLD_LAZY);
    if (!lib || !dlsym(lib, "getpid")) return 1;
#ifdef ChromeReference
    return puts("ChromeMain");
#else
    return puts("cef_initialize");
#endif
#endif
}
#elif defined(GoHost)
// Give the MyGo host a valid built-in feed so that an accidental change
// in eligibility when Electron resources appear is observable.
#include <stdint.h>
#define MODULES "dep\tgithub.com/egoist/mygo\tv0.11.1\n"
#define ENTRY "github.com/egoist/mygo.(*Application).Run"
__attribute__((used,section("__TEXT,__rodata")))
static const char update[] = "https://example.org/app/update-darwin-arm64.json\0"
    "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=";

#define NAMES "runtime.main\0" ENTRY "\0main.main"
_Static_assert(sizeof(MODULES) <= 128, "requires a varint");
__attribute__((used,section("__DATA,__go_buildinfo")))
static const struct {
    unsigned char header[32], length;
    char version[6];
    unsigned char size;
    char modules[sizeof(MODULES)];
} info = { {0xff,' ','G','o',' ','b','u','i','l','d','i','n','f',':',8,2},
           6, "go1.27", sizeof(MODULES)-1, MODULES };

__attribute__((used,section("__DATA_CONST,__gopclntab")))
static const struct {
    uint32_t magic, flags;
    uint64_t count, files, start, names, cu, file, pc, pcln;
    char table[sizeof(NAMES)];
} pcln = {0xfffffff1, 0x08040000, 3, 0, 0, 72, 72+sizeof(NAMES), 0, 0, 0, NAMES};
int main(void) { return 0; }
#elif defined(DYNAMIC)
int main(void) {
#ifdef NOISY
    puts("ChromeMain");
#endif
#ifdef COMPUTED
    (void)dlopen("/usr/lib/libSystem.B.dylib", RTLD_LAZY);
    char path[256];
    snprintf(path, sizeof(path), "%s", "Contents/Frameworks/Renamed.framework/Renamed");
    void *lib = dlopen(path, RTLD_LAZY);
#else
    void *lib = dlopen("Contents/Frameworks/Renamed.framework/Renamed", RTLD_LAZY);
#endif
    int (*entry)(void) = lib ? dlsym(lib, "ElectronMain") : 0;
    return entry ? entry() : 0;
}
#else
extern int ENTRY(void);
int main(void) { return ENTRY(); }
#endif
