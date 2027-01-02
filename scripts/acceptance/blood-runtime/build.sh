#!/bin/bash
# Build the production app sources with a separate, isolated entry point.
set -euo pipefail
source scripts/acceptance-xcode.sh
out=${1:?output directory required}
: "${DUO_TEAM_ID:?signing team required}"
testdir=scripts/acceptance/blood-runtime
stage=$(mktemp -d "$PWD/.bloodprobe.XXXXXXXX")
cleanup() {
    rm -r -- "$stage"
    test ! -e "$stage"
}
trap cleanup EXIT
version=$(awk -F'"' '/^XCODEGEN_VERSION=/ {print $2}' scripts/pinned-xcodegen.sh)
archive="$HOME/Library/Caches/duo-updater/xcodegen-$version/xcodegen.zip"
test -s "$archive" || { echo 'Need the pinned XcodeGen archive' >&2; exit 1; }
generator=$(HOME="$stage" DUO_XCODEGEN_TEST_URL="file://$archive" scripts/pinned-xcodegen.sh)
ditto App/Sources "$stage/Sources"
ditto App/Shared "$stage/Shared"
sed -i '' '/^@main$/d' "$stage/Sources/DuoUpdaterApp.swift"
python3 "$testdir/isolate.py" "$stage/Sources"
cat "$testdir/DesktopLiveProbe.swift" >> "$stage/Sources/AppListModel.swift"
cp "$testdir/Acceptance.swift" "$testdir/DesktopProbe.swift" "$testdir/DesktopArchiveProbe.swift" "$stage/Sources/"
ditto DuoUpdaterCore "$stage/DuoUpdaterCore"
cp "$testdir/ProviderProbe.swift" "$stage/DuoUpdaterCore/Sources/DuoUpdaterCore/"
mkdir "$stage/Fixtures"
for kind in old new native partial nsh nsgo fyne gio moduleOnly cross both mygoLoop collision rust painter gpuiOnly seam pathOnly wrongImpl conflict docOnly custom wry \
    fyneOnly gioOnly nsgoEntry fyneEntry gioEntry corePair plainPair noLoop owned dual v1 v3 v3Both noKit tauriOnly backendOnly nshWeb nshLocal wgpu unsupported \
    mixed oldData badAddress badLength badColumn badLine duplicate standaloneNSH noAssertion \
    foreignRecords eguiDecoy tauriDocs tauriLinks tauriAssigned gpuiLinks fakeBackend fakeCore \
    nshDocs standaloneDocs fakePlatform fakeNSHCore noTauriVersion vendored vendoredPair vendoredForeign unownedVersion \
    alias noWebKitMixed webKitMixed v3Logger twoMajors tauriMixed vendoredDocs \
    v2Direct v2DirectBoth tauriSplit tauriTwoPairs tauriNewPair tauriOldPair tauriBeforeNSH tauriBeforePartialNSH; do
    case "$kind" in
        old|new|native|partial) fixture=Fixture.c ;;
        *) fixture=RuntimeFixture.c ;;
    esac
    extra=()
    case "$kind" in custom|corePair|plainPair|wry|tauriOnly|backendOnly|noTauriVersion|tauriDocs|tauriLinks|tauriAssigned|gpuiLinks|fakeBackend|fakeCore|vendored|vendoredPair|vendoredForeign|unownedVersion|webKitMixed|tauriMixed|vendoredDocs|tauriSplit|tauriTwoPairs|tauriNewPair|tauriOldPair|tauriBeforeNSH|tauriBeforePartialNSH) extra=(-Wl,-needed_framework,WebKit) ;; esac
    case "$kind" in
        oldData) extra=(-Wl,-no_data_const -Wl,-no_fixup_chains) ;;
        rust|painter) extra=(-Wl,-no_fixup_chains) ;;
        seam|mixed) extra=(-Wl,-fixup_chains) ;;
    esac
    clang -O2 -arch arm64 -mmacosx-version-min=15.0 -D"FIXTURE_$kind" \
        -Wl,-needed_framework,AppKit ${extra[@]+"${extra[@]}"} "$testdir/$fixture" -o "$stage/blood"
    /usr/bin/tar -czf "$stage/Fixtures/$kind.tgz" -C "$stage" blood
done

mkdir "$stage/desktop"
desktop="$testdir/DesktopFixture.c"
compiler=(clang -O2 -arch arm64 -mmacosx-version-min=15.0)
for item in "Electron Framework" "Browser Framework" "Chromium Embedded Framework" "Renamed"; do
    "${compiler[@]}" -dynamiclib -DENGINE '-DVERSION="41.4.1"' \
        -install_name "@rpath/$item.framework/$item" "$desktop" -o "$stage/desktop/$item.dylib"
done
"${compiler[@]}" -dynamiclib -DENGINE '-DVERSION="42.10.2"' \
    -install_name "@rpath/Electron Framework.framework/Electron Framework" "$desktop" -o "$stage/desktop/Replacement.dylib"
"${compiler[@]}" -dynamiclib -DENGINE '-DVERSION="43.2.1"' \
    -install_name "@rpath/Electron Framework.framework/Versions/A/Electron Framework" "$desktop" -o "$stage/desktop/Versioned.dylib"
"${compiler[@]}" -dynamiclib -DUNRELATED -install_name @rpath/libUnrelated.dylib "$desktop" -o "$stage/desktop/libUnrelated.dylib"
launcher=("${compiler[@]}" -Wl,-needed_framework,AppKit "$desktop")
standard=-Wl,-rpath,@executable_path/../Frameworks
for entry in ElectronMain ChromeMain Other; do
    engine="Electron Framework"
    if [[ "$entry" == ChromeMain ]]; then engine="Browser Framework"; fi
    "${launcher[@]}" "$standard" "-DENTRY=$entry" "$stage/desktop/$engine.dylib" -o "$stage/desktop/$entry"
done
"${launcher[@]}" -DENTRY=ElectronMain -Wl,-rpath,@loader_path/../PrivateFrameworks "$standard" \
    "$stage/desktop/Electron Framework.dylib" -o "$stage/desktop/Private"
"${launcher[@]}" -DENTRY=ElectronMain "$standard" "$stage/desktop/Versioned.dylib" -o "$stage/desktop/Versioned"
# Link both libraries, but bind ElectronMain to the unrelated one.
"${launcher[@]}" -DENTRY=ElectronMain "$standard" "$stage/desktop/libUnrelated.dylib" \
    "-Wl,-needed_library,$stage/desktop/Electron Framework.dylib" -o "$stage/desktop/WrongOrdinal"
for mode in GoHost DYNAMIC ChromeReference CefReference ChromeLoader CefLoader CefWrong CefSplit; do
    "${launcher[@]}" "-D$mode" -o "$stage/desktop/$mode"
done
"${compiler[@]}" -dynamiclib -DNOTES_PLUGIN -install_name @rpath/Renamed.framework/Renamed \
    "$desktop" -o "$stage/desktop/Notes.dylib"
"${compiler[@]}" -dynamiclib -DNOTES_PLUGIN -DNOTES_IMPORT -install_name @rpath/Renamed.framework/Renamed \
    -Wl,-rpath,@loader_path/.. "$desktop" "$stage/desktop/libUnrelated.dylib" -o "$stage/desktop/NotesImport.dylib"
"${compiler[@]}" -dynamiclib -DNOTES_PLUGIN -DNOTES_ENTRY -install_name @rpath/Renamed.framework/Renamed \
    "$desktop" -o "$stage/desktop/NotesEntry.dylib"
"${launcher[@]}" -DNOTES_LOADER -DLOOKUP_ELECTRON -o "$stage/desktop/NotesElectron"
"${launcher[@]}" -DNOTES_LOADER -o "$stage/desktop/Notes"
"${launcher[@]}" -DNOTES_PATH -o "$stage/desktop/NotesPath"
# These Intel-only fixtures are scanned on disk. They do not require Rosetta.
intel=(clang -O2 -arch x86_64 -mmacosx-version-min=15.0 "$desktop")
"${intel[@]}" -Wl,-needed_framework,AppKit -DNOTES_LOADER -o "$stage/desktop/IntelNotes"
"${intel[@]}" -Wl,-needed_framework,AppKit -DNOTES_LOADER -DLOOKUP_ELECTRON -o "$stage/desktop/IntelElectron"
"${intel[@]}" -dynamiclib -DNOTES_PLUGIN -DNOTES_ENTRY -install_name @rpath/Renamed.framework/Renamed \
    -o "$stage/desktop/IntelNotes.dylib"
"${compiler[@]}" -dynamiclib -DPARTIAL_CEF -install_name "@rpath/Chromium Embedded Framework.framework/Chromium Embedded Framework" \
    "$desktop" -o "$stage/desktop/PartialCef.dylib"
"${launcher[@]}" -DDYNAMIC -DCOMPUTED -o "$stage/desktop/Computed"
"${launcher[@]}" -DChromeLoader -DDUAL_LOOKUP -o "$stage/desktop/DualLookup"
"${launcher[@]}" -DChromeLoader -DBOTH_QUERIES -o "$stage/desktop/BothQueries"
"${launcher[@]}" -DChromeLoader -DDUAL_LOOKUP -DLINKED_CHROME "$standard" \
    "$stage/desktop/Browser Framework.dylib" -o "$stage/desktop/LinkedChrome"
"${launcher[@]}" -DChromeLoader -DNOISY -o "$stage/desktop/NoisyChrome"
"${launcher[@]}" -DDYNAMIC -DNOISY -o "$stage/desktop/NoisyElectron"
"${launcher[@]}" -DCefSplit -DPRIVATE_CEF -o "$stage/desktop/PrivateCef"
"${launcher[@]}" -DCefSplit -DPRIVATE_CEF -DPREFIXED_ROOT -o "$stage/desktop/PrefixedCef"
"${launcher[@]}" -DCefSplit -DPRIVATE_CEF -DPREFIXED_ROOT -DUNUSED_ROOT -o "$stage/desktop/UnusedCef"
"${launcher[@]}" -DCefLoader -DCHROME_FALLBACK -o "$stage/desktop/ChromeFallback"
"${launcher[@]}" -DCefLoader -DCEF_NOTES -o "$stage/desktop/CefNotes"
"${compiler[@]}" -dynamiclib -DCHROME_ONLY \
    -install_name "@rpath/Chromium Embedded Framework.framework/Chromium Embedded Framework" \
    "$desktop" -o "$stage/desktop/ChromeOnly.dylib"
"${launcher[@]}" -DCefSplit -DAMBIGUOUS_CEF -o "$stage/desktop/AmbiguousCef"
"${compiler[@]}" -dynamiclib -DENGINE -DCEF_RESULT=153 '-DVERSION="41.4.1"' '-DCHROME_VERSION="153.0.8000.10"' \
    -install_name "@rpath/Chromium Embedded Framework.framework/Chromium Embedded Framework" \
    "$desktop" -o "$stage/desktop/PrivateCef.dylib"
"${compiler[@]}" -dynamiclib -DNOTES_PLUGIN -install_name @rpath/libUnrelated.dylib \
    "$desktop" -o "$stage/desktop/ShowNotes.dylib"
"${compiler[@]}" -dynamiclib -DCOMMANDS -install_name @rpath/libCommands.dylib \
    "$desktop" -o "$stage/desktop/libCommands.dylib"
"${launcher[@]}" -DHANDLE_PAIR -o "$stage/desktop/OtherHandle"
"${launcher[@]}" -DHANDLE_PAIR -DNAMED_HANDLE -o "$stage/desktop/NamedHandle"
# Include stack spills and the Intel two-handle null check.
for variant in OtherHandle NamedHandle; do
    options=(-DHANDLE_PAIR)
    if [[ $variant == NamedHandle ]]; then options+=(-DNAMED_HANDLE); fi
    "${launcher[@]}" -O0 "${options[@]}" -o "$stage/desktop/Debug$variant"
    "${intel[@]}" -Wl,-needed_framework,AppKit "${options[@]}" -o "$stage/desktop/Intel$variant"
done
"${intel[@]}" -dynamiclib -DNOTES_PLUGIN -install_name @rpath/libUnrelated.dylib \
    -o "$stage/desktop/IntelShowNotes.dylib"
"${launcher[@]}" -DCOPIED_PATH -o "$stage/desktop/CopiedSystem"
"${launcher[@]}" -DCOPIED_PATH -DACTIVE_PLUGIN -o "$stage/desktop/CopiedPlugin"
"${launcher[@]}" -DSYSTEM_ONLY -o "$stage/desktop/SystemOnly"
"${launcher[@]}" -DLOCAL_SYMBOLS "$standard" "$stage/desktop/libCommands.dylib" -o "$stage/desktop/LocalSymbols"
"${launcher[@]}" -DTWO_ENGINES "$standard" "$stage/desktop/Browser Framework.dylib" -o "$stage/desktop/TwoEngines"
"${launcher[@]}" -DCefSplit -DPRIVATE_CEF -DPREFIXED_ROOT -DUNUSED_ROOT -DPRINTABLE -o "$stage/desktop/Printable"

"${launcher[@]}" -DRESOLVED_PATH -o "$stage/desktop/ResolvedOther"
"${launcher[@]}" -DRESOLVED_PATH -DACTIVE_PLUGIN -o "$stage/desktop/ResolvedEntry"
"${launcher[@]}" -DPOSITION_PATH -o "$stage/desktop/PositionOther"
"${launcher[@]}" -DPOSITION_PATH -DACTIVE_PLUGIN -o "$stage/desktop/PositionEntry"
strings=(clang++ -O2 -arch arm64 -mmacosx-version-min=15.0 -Wl,-needed_framework,AppKit -x c++ -DSTRING_PATH "$desktop")
"${strings[@]}" -o "$stage/desktop/StringOther"
"${strings[@]}" -DSTRING_LAYOUT -x assembler-with-cpp "$testdir/DesktopLoader.S" -o "$stage/desktop/StringLayout"
assembly=("${compiler[@]}" -Wl,-needed_framework,AppKit "$testdir/DesktopLoader.S")
"${assembly[@]}" -DSPILL -o "$stage/desktop/SpillOverwrite"
"${assembly[@]}" -DSPILL -DADJACENT -o "$stage/desktop/SpillAdjacent"
"${assembly[@]}" -o "$stage/desktop/SavedLookup"
"${compiler[@]}" -dynamiclib -DELECTRON_ONLY \
    -install_name "@rpath/Chromium Embedded Framework.framework/Chromium Embedded Framework" \
    "$desktop" -o "$stage/desktop/ElectronOnly.dylib"

# Scan the Intel branch targets without running Intel code.
intelAssembly=(clang -O2 -arch x86_64 -mmacosx-version-min=15.0 -Wl,-needed_framework,AppKit "$testdir/DesktopLoader.S")
"${intelAssembly[@]}" -o "$stage/desktop/IntelSavedLookup"
"${intelAssembly[@]}" -DSKIP_FALLBACK -o "$stage/desktop/IntelSkipLookup"
"${intel[@]}" -dynamiclib -DCHROME_ONLY \
    -install_name "@rpath/Chromium Embedded Framework.framework/Chromium Embedded Framework" \
    -o "$stage/desktop/IntelChromeOnly.dylib"
"${intel[@]}" -dynamiclib -DELECTRON_ONLY \
    -install_name "@rpath/Chromium Embedded Framework.framework/Chromium Embedded Framework" \
    -o "$stage/desktop/IntelElectronOnly.dylib"

for prefix in "" Intel; do
    if [[ -z $prefix ]]; then
        branch=("${assembly[@]}")
        library=("${compiler[@]}" "$desktop")
        compare=-O2
    else
        branch=("${intelAssembly[@]}")
        library=("${intel[@]}")
        compare=-O0
    fi
    "${branch[@]}" -DOWNER_PAIR -DOTHER_OWNER -DPLUGIN_FIRST -o "$stage/desktop/${prefix}PluginFirst"
    "${library[@]}" -dynamiclib -DOTHER_PLUGIN -install_name @rpath/libUnrelated.dylib \
        -o "$stage/desktop/${prefix}OtherPlugin.dylib"
    for suffix in "" Bare; do
        host=("${library[@]}")
        if [[ -z $suffix ]]; then host+=(-Wl,-needed_framework,AppKit); fi
        "${host[@]}" -DLAZY_OPEN -o "$stage/desktop/${prefix}LazyOpen$suffix"
        "${host[@]}" "$compare" -DUNKNOWN_TEST -o "$stage/desktop/${prefix}UnknownTest$suffix"
    done
    "${branch[@]}" -DOWNER_PAIR -o "$stage/desktop/${prefix}OwnFallback"
    "${branch[@]}" -DOWNER_PAIR -DOTHER_OWNER -o "$stage/desktop/${prefix}OtherFallback"
    "${branch[@]}" -DNOTES_FIRST -o "$stage/desktop/${prefix}NotesFirst"
    "${branch[@]}" -DNOTES_FIRST -DMISSING_FIRST -o "$stage/desktop/${prefix}MissingFirst"
    "${library[@]}" -dynamiclib -DNOTES_PLUGIN -DNOTES_ENTRY -DOMIT_NOTES \
        -install_name @rpath/Renamed.framework/Renamed -o "$stage/desktop/${prefix}WithoutNotes.dylib"
done
"${launcher[@]}" -DCefSplit -DCHROME_FALLBACK -o "$stage/desktop/SplitFallback"
"${launcher[@]}" -DCefSplit -DCHROME_FALLBACK -DPRINTED_CEF -o "$stage/desktop/PrintedOnly"

"${assembly[@]}" -DGLOBAL_CEF -o "$stage/desktop/GlobalCEF"
"${compiler[@]}" -DGLOBAL_CEF "$testdir/DesktopLoader.S" -o "$stage/desktop/GlobalCEFBare"
sdk=("${assembly[@]}" -DGLOBAL_CEF -DCEF_APPLICATION -x objective-c "$desktop" -framework AppKit)
"${sdk[@]}" -o "$stage/desktop/GlobalOpaque"
"${sdk[@]}" -DPLUGIN_PATH -o "$stage/desktop/GlobalOpaquePlugin"
"${sdk[@]}" -DDIRECT_PATH -DPLUGIN_PATH -o "$stage/desktop/GlobalPlugin"
"${sdk[@]}" -DDIRECT_PATH -o "$stage/desktop/GlobalSDK"
"${intel[@]}" -dynamiclib -DNOTES_PLUGIN -DNOTES_ENTRY '-DVERSION="42.10.2"' \
    -install_name @rpath/Renamed.framework/Renamed -o "$stage/IntelVersion.dylib"
lipo -create "$stage/IntelVersion.dylib" "$stage/desktop/WithoutNotes.dylib" -output "$stage/desktop/UniversalNotes.dylib"

# A fallback placed before main still runs only when the plugin lookup fails.
printf '_openEditor\n_main\n' > "$stage/entry-order"
"${launcher[@]}" -DLAZY_OPEN -DFRONT_HELPER "-Wl,-order_file,$stage/entry-order" -o "$stage/desktop/FrontHelper"

# The weak entry is absent on this CPU, but available in the other slice.
"${launcher[@]}" -DWEAK_ENTRY "$standard" "$stage/desktop/NotesEntry.dylib" -o "$stage/desktop/WeakEntry"
lipo -create "$stage/desktop/Notes.dylib" "$stage/desktop/IntelNotes.dylib" -output "$stage/desktop/WeakNotes.dylib"

browserID="@rpath/Browser Framework.framework/Browser Framework"
"${intel[@]}" -dynamiclib -DCHROME_ONLY -install_name "$browserID" -o "$stage/desktop/IntelBrowser.dylib"
"${compiler[@]}" -dynamiclib -DCHROME_ONLY -DTOKENLESS -install_name "$browserID" "$desktop" -o "$stage/Tokenless.dylib"
# lipo places Intel first. Put the tokenless arm64 image first so a read
# that starts in the correct slice but runs to EOF will find the wrong token.
python3 - "$stage" <<'PYFAT'
from pathlib import Path
import struct, sys
stage = Path(sys.argv[1])
desktop = stage / "desktop"
for arm, name in [(stage / "Tokenless.dylib", "UniversalBrowser.dylib"),
                  (desktop / "Browser Framework.dylib", "VersionedBrowser.dylib")]:
    fat = bytearray(struct.pack(">II", 0xcafebabe, 2) + bytes(40))
    for i, source in enumerate([arm, desktop / "IntelBrowser.dylib"]):
        image = source.read_bytes()
        cpu, subtype = struct.unpack_from("<II", image, 4)
        fat.extend(bytes(-len(fat) % 16384))
        struct.pack_into(">IIIII", fat, 8 + i * 20, cpu, subtype, len(fat), len(image), 14)
        fat.extend(image)
    (desktop / name).write_bytes(fat)
PYFAT

# Run the freshly compiled controls before packaging them for read-only scans.
(
    cd "$stage/desktop"
    nm -m LocalSymbols | grep -E '_dlsym .*from libCommands' >/dev/null
    mkdir -p ../controls/MacOS ../controls/Frameworks/Renamed.framework
    cp NotesEntry.dylib ../controls/Frameworks/Renamed.framework/Renamed
    cp ShowNotes.dylib ../controls/Frameworks/libUnrelated.dylib
    cp libCommands.dylib ../controls/Frameworks/
    browser="Browser Framework"
    cef="Chromium Embedded Framework"
    mkdir -p "../controls/Frameworks/$browser.framework" "../controls/Frameworks/$cef.framework" \
        "../controls/PrivateFrameworks/$cef.framework"
    cp "$browser.dylib" "../controls/Frameworks/$browser.framework/$browser"
    cp "$cef.dylib" "../controls/Frameworks/$cef.framework/$cef"
    cp PrivateCef.dylib "../controls/PrivateFrameworks/$cef.framework/$cef"
    cp CopiedSystem CopiedPlugin DualLookup BothQueries ../controls/MacOS/
    cp OtherHandle NamedHandle DebugOtherHandle DebugNamedHandle SystemOnly LocalSymbols TwoEngines Printable ChromeFallback ../controls/MacOS/
    cp ResolvedOther ResolvedEntry PositionOther PositionEntry StringOther StringLayout ../controls/MacOS/
    cp SpillOverwrite SpillAdjacent SavedLookup ../controls/MacOS/
    cp OwnFallback OtherFallback NotesFirst MissingFirst SplitFallback PrintedOnly ../controls/MacOS/
    cp PluginFirst LazyOpen LazyOpenBare UnknownTest UnknownTestBare GlobalCEF GlobalCEFBare ../controls/MacOS/
    cp FrontHelper WeakEntry GlobalOpaque GlobalOpaquePlugin GlobalPlugin GlobalSDK ChromeMain ../controls/MacOS/
    cd ../controls/MacOS
    check_entry() {
        local name=$1 expected=$2 status=0
        shift 2
        "./$name" "$@" >/dev/null || status=$?
        if [[ $status != "$expected" ]]; then
            echo "$name returned $status, expected $expected" >&2
            exit 1
        fi
    }
    check_entry ResolvedOther 27
    check_entry ResolvedEntry 38
    check_entry PositionOther 27
    check_entry PositionEntry 38
    check_entry StringOther 27
    check_entry StringLayout 27
    check_entry SpillOverwrite 27
    check_entry SpillAdjacent 38
    test "$(./OtherHandle)" = "executed 27"
    test "$(./NamedHandle)" = "executed 38"
    test "$(./DebugOtherHandle)" = "executed 27"
    test "$(./DebugNamedHandle)" = "executed 38"
    test "$(./CopiedSystem | tail -1)" = "executed 0"
    test "$(./CopiedPlugin | tail -1)" = "executed 38"
    test "$(./SystemOnly | tail -1)" = "lookup=0"
    test "$(./LocalSymbols)" = "lookup=0"
    test "$(./TwoEngines)" = "entries=2,1,38"
    check_entry BothQueries 3
    check_entry DualLookup 1
    cp ../../desktop/ChromeOnly.dylib "../Frameworks/$browser.framework/$browser"
    check_entry DualLookup 154
    test "$(./Printable)" = "executed 153"
    cp ../../desktop/UniversalBrowser.dylib "../Frameworks/$browser.framework/$browser"
    check_entry ChromeMain 154
    cp ../../desktop/VersionedBrowser.dylib "../Frameworks/$browser.framework/$browser"
    check_entry ChromeMain 2
    check_entry GlobalOpaquePlugin 27
    check_entry GlobalOpaque 152
    check_entry GlobalPlugin 27
    check_entry GlobalSDK 152
    for weak in LazyOpen UnknownTest GlobalCEF; do
        check_entry "$weak" 27
        check_entry "${weak}Bare" 27
    done
    cp ../../desktop/WeakNotes.dylib ../Frameworks/Renamed.framework/Renamed
    check_entry WeakEntry 27
    cp ../../desktop/NotesEntry.dylib ../Frameworks/Renamed.framework/Renamed
    check_entry FrontHelper 27
    check_entry PluginFirst 27
    cp ../../desktop/OtherPlugin.dylib ../Frameworks/libUnrelated.dylib
    check_entry LazyOpen 38
    check_entry FrontHelper 38
    check_entry PluginFirst 38
    cp ../../desktop/ShowNotes.dylib ../Frameworks/libUnrelated.dylib
    check_entry PluginFirst 27
    check_entry NotesFirst 27
    check_entry MissingFirst 38
    cp ../../desktop/WithoutNotes.dylib ../Frameworks/Renamed.framework/Renamed
    check_entry NotesFirst 38
    cp ../../desktop/UniversalNotes.dylib ../Frameworks/Renamed.framework/Renamed
    check_entry NotesFirst 38
    check_entry PrintedOnly 27 ../Frameworks/libUnrelated.dylib
    check_entry SplitFallback 152
    test "$(./ChromeFallback)" = "executed 152"
    cp ../../desktop/ChromeOnly.dylib "../Frameworks/$cef.framework/$cef"
    test "$(./ChromeFallback)" = "executed 154"
    check_entry SplitFallback 154
    check_entry OtherFallback 6
    check_entry OwnFallback 154
    check_entry SavedLookup 154
    cp ../../desktop/ElectronOnly.dylib "../Frameworks/$cef.framework/$cef"
    check_entry SavedLookup 38
)
/usr/bin/tar -czf "$stage/Fixtures/desktop.tgz" -C "$stage/desktop" .

cat > "$stage/project.yml" <<'YAML'
name: Acceptance
options:
  deploymentTarget:
    macOS: "15.0"
packages:
  DuoUpdaterCore:
    path: DuoUpdaterCore
YAML
# Use the same version of Sparkle as the app.
sed -n '/^  Sparkle:$/,/^    exactVersion:/p' App/project.yml >> "$stage/project.yml"
cat >> "$stage/project.yml" <<'YAML'
targets:
  Acceptance:
    type: application
    platform: macOS
    sources:
      - Sources
      - Shared
      - path: Fixtures
        type: folder
        buildPhase: resources
      - path: ../App/Resources/Localizable.xcstrings
        buildPhase: resources
    dependencies:
      - package: DuoUpdaterCore
      - package: Sparkle
    settings:
      ARCHS: arm64
      SWIFT_VERSION: "6.0"
      PRODUCT_BUNDLE_IDENTIFIER: com.duoupdater.acceptance.blood-runtime
      GENERATE_INFOPLIST_FILE: YES
      INFOPLIST_KEY_LSUIElement: YES
      CODE_SIGN_STYLE: Manual
      CODE_SIGN_IDENTITY: Developer ID Application
      CODE_SIGN_INJECT_BASE_ENTITLEMENTS: NO
      ENABLE_HARDENED_RUNTIME: YES
      OTHER_CODE_SIGN_FLAGS: "--timestamp=none"
YAML
(cd "$stage" && "$generator" generate)
project="$stage/Acceptance.xcodeproj"
pins="$project/project.xcworkspace/xcshareddata/swiftpm"
mkdir -p "$pins"
cp App/Package.resolved "$pins/Package.resolved"
GIT_ALLOW_PROTOCOL=file acceptance_xcodebuild "$stage" "$stage/dd" -quiet -project "$project" -scheme Acceptance \
    -configuration Release -derivedDataPath "$stage/dd" -scmProvider system -skipPackageUpdates \
    -disableAutomaticPackageResolution -jobs 2 DEVELOPMENT_TEAM="$DUO_TEAM_ID" \
    COMPILER_INDEX_STORE_ENABLE=NO 'OTHER_SWIFT_FLAGS=$(inherited) -j2 -num-threads 2' build
app="$stage/dd/Build/Products/Release/Acceptance.app"
codesign --verify --strict --deep "$app"
identity=$(codesign -dv --verbose=4 "$app" 2>&1)
grep -Fqx "TeamIdentifier=$DUO_TEAM_ID" <<<"$identity"
grep -q '^Authority=Developer ID Application: ' <<<"$identity"
ditto "$app" "$out/Acceptance.app"
