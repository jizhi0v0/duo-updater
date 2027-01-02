// Compact Mach-O fixtures for the scanner. Keep the Go records short enough for
// single-byte lengths and the event loop between two other function names.
#include <stdint.h>
#include <stdio.h>

#define MYGO "dep\tgithub.com/egoist/mygo\tv0.11.1\n"
#define MYGO_RUN "github.com/egoist/mygo.(*Application).Run"
#define WAILS2_DIRECT "github.com/wailsapp/wails/v2/pkg/application.(*Application).Run"
#define WAILS3_RUN "github.com/wailsapp/wails/v3/pkg/application.(*App).Run"

#ifdef FIXTURE_tauriMixed
#define FIXTURE_gpuiOnly
#define FIXTURE_tauriOnly
#endif
#ifdef FIXTURE_vendoredDocs
#define FIXTURE_vendoredPair
#endif

#if defined(FIXTURE_noLoop) || defined(FIXTURE_owned) || defined(FIXTURE_dual)
#define MODULES MYGO "dep\tgithub.com/nsgo-dev/nsgo\tv0.8.0\n"
#if defined(FIXTURE_noLoop)
#define ENTRY "other.Run"
#elif defined(FIXTURE_owned)
#define ENTRY "github.com/nsgo-dev/nsgo/internal/platform/macos.Run"
#else
#define ENTRY MYGO_RUN "\0github.com/nsgo-dev/nsgo/internal/platform/macos.Run"
#endif
#elif defined(FIXTURE_v3Logger) || defined(FIXTURE_twoMajors)
#define MODULES MYGO "dep\tgithub.com/wailsapp/wails/v2\tv2.17.8\ndep\tgithub.com/wailsapp/wails/v3\tv3.0.0-beta.24\n"
#ifdef FIXTURE_v3Logger
#define ENTRY "github.com/wailsapp/wails/v2/pkg/logger.New\0" WAILS3_RUN
#else
#define ENTRY WAILS2_DIRECT "\0" WAILS3_RUN
#endif
#elif defined(FIXTURE_v3) || defined(FIXTURE_v3Both)
#define MODULES MYGO "dep\tgithub.com/wailsapp/wails/v3\tv3.0.0-beta.24\n"
#ifdef FIXTURE_v3
#define ENTRY WAILS3_RUN
#else
#define ENTRY MYGO_RUN "\0" WAILS3_RUN
#endif
#elif defined(FIXTURE_v1)
#define MODULES MYGO "dep\tgithub.com/wailsapp/wails\tv1.16.9\n"
#define ENTRY "github.com/wailsapp/wails.(*App).Run"
#elif defined(FIXTURE_nsgoEntry) || defined(FIXTURE_fyneEntry) || defined(FIXTURE_gioEntry)
#define MODULES "dep\texample.org/helper\tv1.0.1\n"
#if defined(FIXTURE_nsgoEntry)
#define ENTRY "github.com/nsgo-dev/nsgo/internal/platform/macos.Run"
#elif defined(FIXTURE_fyneEntry)
#define ENTRY "fyne.io/fyne/v2/app.(*fyneApp).Run"
#else
#define ENTRY "gioui.org/app.Main"
#endif
#elif defined(FIXTURE_fyneOnly)
#define MODULES "dep\tfyne.io/fyne/v2\tv2.8.5\n"
#define ENTRY "fyne.io/fyne/v2/app.(*fyneApp).Run.func1"
#elif defined(FIXTURE_gioOnly)
#define MODULES "dep\tgioui.org\tv0.10.3\n"
#define ENTRY "gioui.org/app.Main.func1"
#elif defined(FIXTURE_nsgo) || defined(FIXTURE_moduleOnly)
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
#elif defined(FIXTURE_cross) || defined(FIXTURE_both) || defined(FIXTURE_mygoLoop) || \
      defined(FIXTURE_v2Direct) || defined(FIXTURE_v2DirectBoth)
#define MODULES MYGO "dep\tgithub.com/wailsapp/wails/v2\tv2.17.8\n"
#if defined(FIXTURE_mygoLoop)
#define ENTRY MYGO_RUN
#elif defined(FIXTURE_v2Direct)
#define ENTRY WAILS2_DIRECT
#elif defined(FIXTURE_v2DirectBoth)
#define ENTRY WAILS2_DIRECT "\0" MYGO_RUN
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

// Identical crate candidates, different load commands and implementations.
#ifdef FIXTURE_noWebKitMixed
#define FIXTURE_corePair
#define FIXTURE_pathOnly
#endif
#ifdef FIXTURE_webKitMixed
#define FIXTURE_corePair
#define FIXTURE_gpuiOnly
#endif

// Model the observed 64-bit rustc Location layout. String literals go in
// __TEXT,__cstring and the linker fixes up their addresses in __DATA_CONST.
struct location {
    const char *file;
    uint64_t length;
    uint32_t line, column;
};
#define LOC(path, line) {path, sizeof(path) - 1, line, 6}
#define FILE_PAIR(path) LOC(path, 19), LOC(path, 57)
#ifdef FIXTURE_oldData
#define RECORDS __attribute__((used,section("__DATA,__const"))) static const struct location
#else
#define RECORDS __attribute__((used,section("__DATA_CONST,__const"))) static const struct location
#endif

#if defined(FIXTURE_rust)
#define WINDOW "/build/project//crates/gpui/src/window.rs"
#elif defined(FIXTURE_seam)
#define WINDOW "/build/project/gpui-0.3.0//src/window.rs"
#else
#define WINDOW "crates/gpui/src/window.rs"
#endif
#define SCENE "crates/gpui/src/scene.rs"
#if defined(FIXTURE_rust) || defined(FIXTURE_gpuiOnly) || defined(FIXTURE_seam) || defined(FIXTURE_conflict) || defined(FIXTURE_pathOnly) || defined(FIXTURE_mixed) || defined(FIXTURE_gpuiLinks)
RECORDS gui[] = { FILE_PAIR(WINDOW), FILE_PAIR(SCENE) };
#elif defined(FIXTURE_alias)
RECORDS gui[] = { FILE_PAIR("gpui/src/app.rs"), FILE_PAIR("gpui/src/./app.rs") };
#elif defined(FIXTURE_badAddress)
RECORDS gui[] = { FILE_PAIR(WINDOW), LOC(SCENE, 19), {&SCENE[1], sizeof(SCENE) - 2, 57, 6} };
#elif defined(FIXTURE_badLength)
RECORDS gui[] = { FILE_PAIR(WINDOW), LOC(SCENE, 19), {SCENE, sizeof(SCENE), 57, 6} };
#elif defined(FIXTURE_badColumn)
RECORDS gui[] = { FILE_PAIR(WINDOW), LOC(SCENE, 19), {SCENE, sizeof(SCENE) - 1, 57, 0} };
#elif defined(FIXTURE_badLine)
RECORDS gui[] = { FILE_PAIR(WINDOW), LOC(SCENE, 19), LOC(SCENE, 0) };
#elif defined(FIXTURE_duplicate)
RECORDS gui[] = { FILE_PAIR(WINDOW), LOC(SCENE, 19), LOC(SCENE, 19) };
#endif
#if defined(FIXTURE_oldData) || defined(FIXTURE_painter) || defined(FIXTURE_wgpu) || defined(FIXTURE_unsupported) || defined(FIXTURE_conflict) || defined(FIXTURE_wrongImpl) || defined(FIXTURE_mixed) || defined(FIXTURE_eguiDecoy)
RECORDS immediate[] = { FILE_PAIR("registry/egui-0.33.3/src/context.rs"),
                        FILE_PAIR("registry/egui-0.33.3/src/ui.rs") };
#endif
// A source browser may display a crate's paths without owning any of its
// locations. Give its own code two fully valid, independent location pairs.
#if defined(FIXTURE_foreignRecords) || defined(FIXTURE_fakeCore) || defined(FIXTURE_fakeBackend) || \
    defined(FIXTURE_fakePlatform) || defined(FIXTURE_fakeNSHCore)
RECORDS browser[] = { FILE_PAIR("crates/browser/src/render.rs"), FILE_PAIR("crates/browser/src/main.rs") };
#endif

#define TAURI "registry/tauri-2.13.1/src/"
#define BACKEND "registry/tauri-runtime-wry-2.14.0/src/lib.rs"
#if defined(FIXTURE_vendored) || defined(FIXTURE_vendoredPair)
#define NESTED "/build/tauri/src/vendor/tauri-runtime-wry/src/"
RECORDS vendor[] = { FILE_PAIR(NESTED "lib.rs"), FILE_PAIR(NESTED "window.rs") };
#endif
#ifdef FIXTURE_vendoredForeign
#define FOREIGN "/build/tauri-2.13.1/src/vendor/foreign/src/"
RECORDS vendor[] = { FILE_PAIR(FOREIGN "lib.rs"), FILE_PAIR(FOREIGN "window.rs") };
#endif
#if defined(FIXTURE_noTauriVersion) || defined(FIXTURE_vendoredPair) || defined(FIXTURE_unownedVersion)
RECORDS workspace[] = { FILE_PAIR("crates/tauri/src/app.rs"), FILE_PAIR("crates/tauri/src/lib.rs") };
#endif
#if defined(FIXTURE_custom) || defined(FIXTURE_noKit) || defined(FIXTURE_tauriOnly) || \
    defined(FIXTURE_corePair) || defined(FIXTURE_plainPair) || defined(FIXTURE_fakeBackend)
RECORDS tauri[] = { FILE_PAIR(TAURI "webview/plugin.rs"), FILE_PAIR(TAURI "app.rs") };
#endif
#if defined(FIXTURE_custom) || defined(FIXTURE_noKit) || defined(FIXTURE_backendOnly) || \
    defined(FIXTURE_corePair) || defined(FIXTURE_fakeCore)
RECORDS backend[] = { FILE_PAIR(BACKEND) };
#endif

// Put the backend before both core groups. A scan can settle the badge
// after the first complete pair but must see the rest to resolve a version.
#if defined(FIXTURE_tauriSplit) || defined(FIXTURE_tauriTwoPairs) || \
    defined(FIXTURE_tauriNewPair) || defined(FIXTURE_tauriOldPair)
#define OLDER "registry/tauri-1.6.7/src/"
RECORDS registry[] = {
    FILE_PAIR(BACKEND),
    FILE_PAIR(OLDER "app.rs"),
#if defined(FIXTURE_tauriTwoPairs) || defined(FIXTURE_tauriOldPair)
    FILE_PAIR(OLDER "webview/plugin.rs"),
#endif
    FILE_PAIR(TAURI "webview/plugin.rs"),
#if defined(FIXTURE_tauriTwoPairs) || defined(FIXTURE_tauriNewPair)
    FILE_PAIR(TAURI "app.rs"),
#endif
};
#endif

// Even fully formed records must not promote documentation links into paths.
#ifdef FIXTURE_tauriLinks
#define DOC "//docs.example.org/"
#else
#define DOC "source=//docs.example.org/"
#endif
#define DOC_CORE DOC "tauri-2.13.1/src/"
#define DOC_WRY DOC "tauri-runtime-wry-2.14.0/src/lib.rs"
#if defined(FIXTURE_tauriLinks) || defined(FIXTURE_tauriAssigned) || defined(FIXTURE_gpuiLinks)
RECORDS linked[] = { FILE_PAIR(DOC_CORE "webview/plugin.rs"), FILE_PAIR(DOC_CORE "app.rs"), FILE_PAIR(DOC_WRY) };
#endif

#if defined(FIXTURE_nsh) || defined(FIXTURE_nshWeb) || defined(FIXTURE_nshLocal) || \
    defined(FIXTURE_standaloneNSH) || defined(FIXTURE_noAssertion) || defined(FIXTURE_fakePlatform)
RECORDS core[] = { FILE_PAIR("crates/nsh-core/src/core/mod.rs"), FILE_PAIR("crates/nsh-core/src/lib.rs") };
#endif
#if defined(FIXTURE_standaloneNSH) || defined(FIXTURE_noAssertion) || defined(FIXTURE_fakeNSHCore)
RECORDS platform[] = { FILE_PAIR("crates/nsh-platform-macos/src/app.rs"), FILE_PAIR("crates/nsh-platform-macos/src/lib.rs") };
#endif
#if defined(FIXTURE_nshDocs) || defined(FIXTURE_standaloneDocs)
RECORDS linkedNSH[] = { FILE_PAIR(DOC "nsh-core/src/core/mod.rs"), FILE_PAIR(DOC "nsh-core/src/lib.rs"),
                        FILE_PAIR(DOC "nsh-platform-macos/src/app.rs"), FILE_PAIR(DOC "nsh-platform-macos/src/lib.rs") };
#endif
// The linker may reorder separate arrays. Keep a full WebKit runner and
// the competing NSH records together, over one 64 KiB read window apart.
// The control has identical paths and implementation, but no second line.
#if defined(FIXTURE_tauriBeforeNSH) || defined(FIXTURE_tauriBeforePartialNSH)
#ifdef FIXTURE_tauriBeforeNSH
#define LATE_PAIR(path) FILE_PAIR(path)
#else
#define LATE_PAIR(path) LOC(path, 19), LOC(path, 19)
#endif
RECORDS runners[] = {
    FILE_PAIR(BACKEND), FILE_PAIR(TAURI "webview/plugin.rs"), FILE_PAIR(TAURI "app.rs"),
    [3000] = LATE_PAIR("crates/nsh-core/src/core/mod.rs"),
    LATE_PAIR("crates/nsh-core/src/lib.rs"),
    LATE_PAIR("crates/nsh-platform-macos/src/app.rs"),
    LATE_PAIR("crates/nsh-platform-macos/src/lib.rs")
};
#endif

#if defined(FIXTURE_standaloneNSH) || defined(FIXTURE_standaloneDocs) || defined(FIXTURE_fakePlatform) || defined(FIXTURE_fakeNSHCore) || \
    defined(FIXTURE_tauriBeforeNSH) || defined(FIXTURE_tauriBeforePartialNSH)
__attribute__((used,section("__TEXT,__const")))
static const char entry[] = "run_app must be called on the main thread";
#endif

// Model Rust's implementation strings separately from its panic locations.
// Keep the wrong-section and missing-path cases independent.
#if defined(FIXTURE_rust) || defined(FIXTURE_gpuiOnly) || defined(FIXTURE_seam) || defined(FIXTURE_wrongImpl) || \
    defined(FIXTURE_conflict) || defined(FIXTURE_docOnly) || defined(FIXTURE_badAddress) || defined(FIXTURE_badLength) || \
    defined(FIXTURE_badColumn) || defined(FIXTURE_badLine) || defined(FIXTURE_duplicate) || defined(FIXTURE_alias) || \
    defined(FIXTURE_foreignRecords) || defined(FIXTURE_eguiDecoy) || defined(FIXTURE_gpuiLinks)
__attribute__((used,section("__TEXT,__const")))
static const char app[] = "gpui::app::App";
#endif
#if defined(FIXTURE_oldData) || defined(FIXTURE_painter) || defined(FIXTURE_wgpu) || defined(FIXTURE_unsupported) || defined(FIXTURE_conflict) || defined(FIXTURE_docOnly) || defined(FIXTURE_mixed) || defined(FIXTURE_eguiDecoy)
__attribute__((used,section("__TEXT,__const")))
static const char context[] = "egui::context::Context";
#endif

int main(void) {
#ifdef FIXTURE_vendoredDocs
    puts("https://docs.example.org/tauri-9.9.9/src/lib.rs");
#endif
    puts("/build/gpui-migration/Window.m");
    puts("https://example.org/egui-guide");
    puts("/images/gpui-logo.png");
#ifdef FIXTURE_docOnly
    puts("source=//docs.example.org/gpui-0.3.0/src/app.rs");
    puts("crates/gpui/src/window.rs");
    puts("registry/egui-0.33.3/src/context.rs");
    puts("egui/src/ui.rs");
#endif
#if defined(FIXTURE_standaloneNSH) || defined(FIXTURE_noAssertion)
    puts("crates/nsh-core/src/core/mod.rs");
    puts("crates/nsh-platform-macos/src/app.rs");
    puts("run_app must be called on the main thread"); // Wrong section alone must not count.
#endif
    puts("Documentation: //docs.example.org/gpui-0.3.0/src/app.rs");
    puts("See //docs.example.org/egui-0.33.3/src/context.rs");
    puts("//docs.example.org/gpui-0.3.0/src/app.rs");
    puts("//docs.example.org/egui-0.33.3/src/context.rs");
    puts("https://example.org/gpui-0.3.0/src/app.rs");
    puts("https://example.org/egui-0.33.3/src/context.rs");
#if defined(FIXTURE_foreignRecords) || defined(FIXTURE_eguiDecoy)
    puts(WINDOW);
    puts(SCENE);
#endif
#ifdef FIXTURE_unownedVersion
    puts("documentation/tauri-2.13.1/src/lib.rs");
#elif defined(FIXTURE_fakeCore)
    puts(TAURI "webview/plugin.rs");
    puts(TAURI "app.rs");
#elif defined(FIXTURE_fakeBackend)
    puts(BACKEND);
#elif defined(FIXTURE_fakePlatform)
    puts("crates/nsh-platform-macos/src/app.rs");
    puts("crates/nsh-platform-macos/src/lib.rs");
#elif defined(FIXTURE_fakeNSHCore)
    puts("crates/nsh-core/src/core/mod.rs");
    puts("crates/nsh-core/src/lib.rs");
#elif defined(FIXTURE_tauriDocs)
    puts(DOC_CORE "webview/plugin.rs");
    puts(DOC_WRY);
#endif
#if defined(FIXTURE_wry) || defined(FIXTURE_custom) || defined(FIXTURE_plainPair) || defined(FIXTURE_tauriDocs) || \
    defined(FIXTURE_tauriAssigned) || defined(FIXTURE_tauriLinks) || defined(FIXTURE_gpuiLinks)
    puts("registry/wry-0.55.1/src/wkwebview/mod.rs");
#elif defined(FIXTURE_nshWeb) || defined(FIXTURE_nshLocal)
    puts("crates/nsh-core/src/core/mod.rs");
    puts("crates/gpui/src/app.rs");
#ifdef FIXTURE_nshWeb
    puts("/cargo/git/checkouts/wry-0123456789abcdef/123abcd/src/wkwebview/mod.rs");
#else
    puts("app/src/wkwebview/mod.rs");
    puts("href=\"//docs.example.org/wry-0.55.1/src/wkwebview/mod.rs");
#endif
#elif defined(FIXTURE_wgpu) || defined(FIXTURE_unsupported)
    puts("registry/egui-0.33.3/src/context.rs");
    puts("app/src/native/glow_integration.rs");
#ifdef FIXTURE_wgpu
    puts("registry/egui-wgpu-0.33.3/src/renderer.rs");
#endif
#elif defined(FIXTURE_rust)
    puts("/build/project//crates/gpui/src/window.rs");
    puts("registry/wry-0.55.1/src/wkwebview/mod.rs");
#elif defined(FIXTURE_painter)
    puts("registry/egui-0.33.3/src/context.rs");
    puts("eframe/src/native/glow_integration.rs");
    puts("app/src/native/wgpu_integration.rs");
#elif defined(FIXTURE_seam)
    puts("/build/project/gpui-0.3.0//src/window.rs");
#elif defined(FIXTURE_conflict)
    puts("crates/gpui/src/app.rs");
    puts("registry/egui-0.33.3/src/context.rs");
#elif defined(FIXTURE_pathOnly)
    puts("crates/gpui/src/app.rs");
    puts("gpui::app::App");
#elif defined(FIXTURE_wrongImpl)
    puts("registry/egui-0.33.3/src/context.rs");
    puts("egui::context::Context");
    puts("gpui::app::App");
#elif defined(FIXTURE_gpuiOnly)
    puts("crates/gpui/src/app.rs");
    puts("app/src/wkwebview/mod.rs");
    puts("href=\"//docs.example.org/wry-0.55.1/src/wkwebview/mod.rs");
#endif
    return 0;
}
