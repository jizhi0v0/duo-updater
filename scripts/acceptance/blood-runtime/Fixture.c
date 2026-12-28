// Mach-O samples exercise the real section and load-command readers.
// The old compiler simulates activation of an already installed toolchain.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <limits.h>

int main(int argc, char **argv) {
#if defined(FIXTURE_nsh)
    puts("crates/nsh-core/src/core/mod.rs");
#elif !defined(FIXTURE_native)
    puts("BLOOD_BACKTRACE");
#if !defined(FIXTURE_partial)
    puts("BloodUiWindowDidFailToEnterFullScreenNotification");
    fputs("blood trap: %s in %.*s (expr %d)\n", stdout);
    puts("store vintage ");
#if defined(FIXTURE_old)
    puts("0.0.24");
    const char *root = getenv("BLOOD_HOME");
    char cwd[PATH_MAX];
    if (!getcwd(cwd, sizeof cwd) || strcmp(cwd, "/")) return 5;
    if (argc != 2 || strcmp(argv[1], "update") || !root || chdir(root)
        || access("acceptance-only", F_OK)) return 2;
    FILE *marker = fopen("invoked", "w");
    if (!marker || fclose(marker)) return 4;
    if (!access("no-change", F_OK)) return 0;
    if (symlink("toolchains/v0.0.25", "next") || rename("next", "default")) return 3;
#else
    puts("0.0.25");
#endif
#endif
#endif
    return 0;
}
