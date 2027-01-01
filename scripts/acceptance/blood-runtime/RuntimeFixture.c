// Compact Mach-O fixtures for the scanner. Keep the Go records short enough for
// single-byte lengths and the event loop between two other function names.
#include <stdint.h>
#include <stdio.h>

#if defined(FIXTURE_nsgo) || defined(FIXTURE_moduleOnly)
#define MODULES "dep\tgithub.com/nsgo-dev/nsgo\tv0.8.0\n"
#ifdef FIXTURE_nsgo
#define ENTRY "github.com/nsgo-dev/nsgo/internal/platform/macos.Run"
#else
#define ENTRY "github.com/nsgo-dev/nsgo/internal/platform/macos.Run.func1"
#endif
#elif defined(FIXTURE_fyne)
#define MODULES "dep\tfyne.io/fyne/v2\tv2.8.5\n"
#define ENTRY "fyne.io/fyne/v2/app.(*fyneApp).Run"
#elif defined(FIXTURE_gio)
#define MODULES "dep\tgioui.org\tv0.10.3\n"
#define ENTRY "gioui.org/app.osMain"
#elif defined(FIXTURE_cross) || defined(FIXTURE_both) || defined(FIXTURE_mygoLoop)
#define MODULES "dep\tgithub.com/egoist/mygo\tv0.11.1\ndep\tgithub.com/wailsapp/wails/v2\tv2.17.8\n"
#if defined(FIXTURE_mygoLoop)
#define ENTRY "github.com/egoist/mygo.(*Application).Run"
#elif defined(FIXTURE_cross)
#define ENTRY "github.com/wailsapp/wails/v2.Run"
#else
#define ENTRY "github.com/wailsapp/wails/v2.Run\0github.com/egoist/mygo.(*Application).Run"
#endif
#endif

#ifdef MODULES
// The same syntactically valid feed in each image makes wrong attribution observable.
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
#endif

int main(void) {
    puts("/build/gpui-migration/Window.m");
    puts("https://example.org/egui-guide");
#if defined(FIXTURE_custom) || defined(FIXTURE_wry)
    puts("registry/wry-0.55.1/src/wkwebview/mod.rs");
#ifdef FIXTURE_custom
    puts("registry/tauri-2.13.1/src/webview/plugin.rs");
    puts("registry/tauri-runtime-wry-2.14.0/src/lib.rs");
#endif
#elif defined(FIXTURE_rust)
    puts("registry/gpui-0.3.0/src/window.rs");
    puts("registry/wry-0.55.1/src/wkwebview/mod.rs");
#elif defined(FIXTURE_painter)
    puts("registry/egui-0.33.3/src/context.rs");
    puts("registry/eframe-0.33.3/src/native/glow_integration.rs");
    puts("app/src/native/wgpu_integration.rs");
#elif defined(FIXTURE_gpuiOnly)
    puts("crates/gpui/src/app.rs");
    puts("app/src/wkwebview/mod.rs");
#endif
    return 0;
}
