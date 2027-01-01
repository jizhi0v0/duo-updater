// The probe scans these images on disk. It never runs the sample applications.
#include <dlfcn.h>
#include <stdio.h>

#if defined(ENGINE)
#ifndef CHROME_VERSION
#define CHROME_VERSION "152.0.7977.65"
#endif
__attribute__((used)) static const char ua[] = "ua Electron/" VERSION " Chrome/" CHROME_VERSION;
int ElectronMain(void) { return 1; }
int ChromeMain(void) { return 2; }
int Other(void) { return 3; }
int cef_initialize(void) { return 1; }
int cef_execute_process(void) { return 2; }
void cef_shutdown(void) {}
#elif defined(NOTES_PLUGIN)
int ShowNotes(void) { return 27; }
#elif defined(NOTES_LOADER)
int main(void) {
    puts("ElectronMain");
    void *lib = dlopen("@executable_path/../Frameworks/Renamed.framework/Renamed", RTLD_LAZY);
    int (*entry)(void) = lib ? dlsym(lib, "ShowNotes") : 0;
    return entry ? entry() : 0;
}
#elif defined(UNRELATED)
int ElectronMain(void) { return 0; }
#elif defined(ChromeReference) || defined(CefReference) || defined(ChromeLoader) || \
      defined(CefLoader) || defined(CefWrong) || defined(CefSplit)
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
static const char directory[] __attribute__((used,section("__TEXT,__const"))) = CEF_DIRECTORY;
#ifdef AMBIGUOUS_CEF
static const char alternate[] __attribute__((used,section("__TEXT,__const"))) = "../PrivateFrameworks";
#endif
static const char image[] __attribute__((used,section("__TEXT,__const"))) = CEF_IMAGE;
#endif
int main(int argc, char **argv) {
#ifdef ChromeLoader
#ifdef NOISY
    puts("ElectronMain");
#endif
    void *lib = dlopen(chrome.path, RTLD_LAZY);
    return lib && dlsym(lib, "ChromeMain") != NULL;
#elif defined(CefLoader) || defined(CefWrong) || defined(CefSplit)
#ifdef CefSplit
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
#elif defined(CefWrong)
    const char *path = "../Other/" CEF_IMAGE;
#else
    const char *path = "../Frameworks/" CEF_IMAGE;
#endif
    void *lib = dlopen(path, RTLD_LAZY);
    return lib && dlsym(lib, "cef_initialize") && dlsym(lib, "cef_execute_process") && dlsym(lib, "cef_shutdown");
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
    void *lib = dlopen("Contents/Frameworks/Renamed.framework/Renamed", RTLD_LAZY);
    int (*entry)(void) = lib ? dlsym(lib, "ElectronMain") : 0;
    return entry ? entry() : 0;
}
#else
extern int ENTRY(void);
int main(void) { return ENTRY(); }
#endif
