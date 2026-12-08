#!/bin/bash
# Identity of the .app or installer inside a downloaded .dmg / .zip / .pkg, read
# without launching or executing anything.
#
#   .agents/skills/coverage-discovery/scripts/check-bundle.sh <file.dmg|file.zip|file.pkg> [...]
#   .agents/skills/coverage-discovery/scripts/check-bundle.sh --diff <old-package> <new-package>
#
# DMGs are mounted read-only and detached; ZIPs and PKGs are expanded into a
# temporary directory. Exit codes are read directly, never through a pipe.
set -u

LARGE_MB="${CHECK_BUNDLE_LARGE_MB:-500}"
PKG_RISK_REGEX='TCC\.db|tccutil|LaunchDaemons|LaunchAgents|PrivilegedHelperTools|killall|pkill|osascript|open[[:space:]]+-a|chmod|chown|sudo'

inspect_app() {
  local app="$1"
  local P="$app/Contents/Info.plist"
  for k in CFBundleIdentifier CFBundleName CFBundleShortVersionString CFBundleVersion LSMinimumSystemVersion SUFeedURL; do
    printf '  %s=%s\n' "$k" "$(/usr/libexec/PlistBuddy -c "Print :$k" "$P" 2>/dev/null || echo '<none>')"
  done
  # PyInstaller writes the executable as `MacOS/aw-qt` (ActivityWatch 0.14.1).
  local e exe archs
  e=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$P" 2>/dev/null || true)
  exe="$app/Contents/MacOS/${e#MacOS/}"
  if [ -n "$e" ] && [ -f "$exe" ]; then
    archs=$(lipo -archs "$exe" 2>/dev/null || echo '<non-macho>')
  else
    archs='<missing>'
  fi
  echo "  archs=$archs"
  # The arm64e slice's pointer-authentication ABI (`otool -hv` caps, USR00 or
  # USR01): macOS 15.7.9 kills a USR00 slice even with arm64 beside it.
  # `otool` is a developer-tools shim like `strings` below.
  case " $archs " in *" arm64e "*) xcode-select -p >/dev/null 2>&1 \
    && echo "  arm64e-ptrauth=$(otool -hv -arch arm64e "$exe" | awk 'END {print $4}')";; esac
  codesign -dvv "$app" 2>&1 | grep -E '^(Identifier|TeamIdentifier)=' | sed 's/^/  /'
  codesign --verify --deep --strict "$app" 2>/dev/null; echo "  codesign-verify-exit=$?"
  spctl -a -vv -t exec "$app" 2>&1 | grep -E '^source=' | sed 's/^/  spctl /'
  # Nested apps and login items: a long-running helper keeps executing the old
  # code after the bundle is swapped (SKILL.md, one-click gate).
  find "$app/Contents" -mindepth 2 -maxdepth 4 -name '*.app' -type d 2>/dev/null | while read -r n; do
    local np="$n/Contents/Info.plist"
    printf '  nested %s id=%s LSUIElement=%s LSBackgroundOnly=%s\n' "${n#$app/}" \
      "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$np" 2>/dev/null)" \
      "$(/usr/libexec/PlistBuddy -c 'Print :LSUIElement' "$np" 2>/dev/null || echo -)" \
      "$(/usr/libexec/PlistBuddy -c 'Print :LSBackgroundOnly' "$np" 2>/dev/null || echo -)"
  done
  # Everything else that runs without being opened — the places
  # `BundleDiff.privilegedComponents` watches. A system extension or launchd job
  # is not a nested app, and the loop above never saw TaskExplorer's.
  for d in Contents/Library/SystemExtensions Contents/XPCServices Contents/Library/LaunchServices \
           Contents/Library/LaunchAgents Contents/Library/LaunchDaemons; do
    [ -d "$app/$d" ] || continue
    find "$app/$d" -mindepth 1 -maxdepth 1 2>/dev/null | while read -r c; do printf '  component %s\n' "${c#$app/}"; done
  done
  # An updater with no SUFeedURL: electron-builder's `app-update.yml` (read as
  # `ElectronUpdateConfig.parse` does: flat top-level scalars, one quoting) and a
  # Sparkle.framework whose feed is set at runtime (AltTab), where
  # `AppScanner.sparkleFrameworks` looks: top level and one framework deep.
  local yml="$app/Contents/Resources/app-update.yml"
  if [ -f "$yml" ]; then
    printf '  updater electron-updater%s\n' "$(tr -d '\r' < "$yml" \
      | sed -nE "s/^(provider|owner|repo|url):[[:space:]]*['\"]?([^'\"]*)['\"]?[[:space:]]*\$/ \1=\2/p" | tr -d '\n')"
  fi
  for s in "$app/Contents/Frameworks/Sparkle.framework" "$app"/Contents/Frameworks/*.framework/Frameworks/Sparkle.framework; do
    [ -e "$s" ] && printf '  updater sparkle-framework %s\n' "${s#$app/}"
  done
  # The app naming its own GitHub releases: a sign it updates itself, which a
  # bundle without SUFeedURL or an updater framework does not otherwise show
  # (Lapce reads `api.github.com/repos/lapce/lapce/releases/latest`).
  # `/usr/bin/strings` is a shim that exists without the command-line tools and
  # then asks to install them (a dialog), so ask `xcode-select -p` first.
  if [ -f "$exe" ] && xcode-select -p >/dev/null 2>&1; then
    strings -a "$exe" 2>/dev/null \
      | grep -oE '(api\.github\.com/repos|github\.com)/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/releases(/latest|/download/)?' \
      | sort -u | head -5 | sed 's/^/  exe-references /'
  elif ! xcode-select -p >/dev/null 2>&1; then
    echo "  exe-references unavailable: no developer tools (xcode-select -p fails)"
  fi
}

inspect_pkg() {
  local f="$1"
  local t="$2"
  local sig_out spctl_out spctl_src
  sig_out=$(pkgutil --check-signature "$f" 2>&1 || true)
  printf '  pkg-signature %s\n' "$(printf '%s\n' "$sig_out" | awk -F': ' '/Status:/{print $2; exit}' | sed 's/^$/unknown/')"
  local signer
  signer=$(printf '%s\n' "$sig_out" | sed -nE 's/^[[:space:]]*1\. (.*)$/\1/p' | head -1)
  [ -n "$signer" ] && echo "  pkg-signer $signer"
  local spctl_status
  if spctl_out=$(spctl -a -vv -t install "$f" 2>&1); then
    spctl_status="accepted"
  else
    spctl_status="rejected"
  fi
  spctl_src=$(printf '%s\n' "$spctl_out" | grep -E '^source=' | head -1)
  if [ -n "$spctl_src" ]; then
    echo "  pkg-spctl $spctl_status $spctl_src"
  else
    echo "  pkg-spctl $spctl_status"
  fi

  if ! pkgutil --expand-full "$f" "$t/pkg" >/dev/null 2>&1; then
    echo "  pkg-expand failed"
    return
  fi

  # Audit install scripts (never execute them).
  find "$t/pkg" -type f -path '*/Scripts/*' 2>/dev/null | sort | while IFS= read -r sc; do
    local rel="${sc#$t/pkg/}"
    local hits
    hits=$(grep -IoE "$PKG_RISK_REGEX" "$sc" 2>/dev/null | sort -u | tr '\n' ',' | sed 's/,$//')
    if [ -n "$hits" ]; then
      echo "  pkg-script $rel risk=$hits"
    else
      echo "  pkg-script $rel ok"
    fi
  done

  # Flag payload paths outside /Applications (daemons, agents, privileged helpers).
  for d in Library/LaunchDaemons Library/LaunchAgents Library/PrivilegedHelperTools Library/SystemExtensions; do
    find "$t/pkg" -path "*/Payload/$d/*" -mindepth 1 -maxdepth 6 2>/dev/null | sort | while IFS= read -r c; do
      echo "  pkg-component ${c#$t/pkg/}"
    done
  done

  local app
  app=$(find "$t/pkg" -maxdepth 5 -name '*.app' -type d 2>/dev/null | head -1)
  if [ -n "$app" ]; then
    inspect_app "$app"
  else
    echo "  no .app found inside expanded pkg"
  fi
}

inspect_one() {
  local f="$1"
  local t root app size_bytes size_mb threshold_bytes
  t=$(mktemp -d "${TMPDIR:-/tmp}/check-bundle.XXXX")

  if [ ! -f "$f" ]; then
    echo "== $f: file not found"
    rm -rf "$t"
    return 1
  fi

  size_bytes=$(stat -f%z "$f" 2>/dev/null || wc -c < "$f" | tr -d ' ')
  size_mb=$(( size_bytes / 1048576 ))
  threshold_bytes=$(( LARGE_MB * 1048576 ))

  case "$f" in
    *.dmg)
      if ! hdiutil attach -nobrowse -readonly -noautoopen -mountpoint "$t/m" "$f" >/dev/null 2>&1; then
        echo "== $f: attach failed (already mounted?)"
        rm -rf "$t"
        return 1
      fi
      root="$t/m"
      echo "== $f"
      echo "  size-bytes=$size_bytes (${size_mb} MB)"
      [ "$size_bytes" -ge "$threshold_bytes" ] && echo "  warning large-archive >=${LARGE_MB}MB: verify ditto unpack duration against 300s deadline"
      app=$(find "$root" -maxdepth 2 -name '*.app' -type d | head -1)
      if [ -z "$app" ]; then echo "  no .app at the top of the archive"; else inspect_app "$app"; fi
      ;;
    *.zip)
      echo "== $f"
      echo "  size-bytes=$size_bytes (${size_mb} MB)"
      [ "$size_bytes" -ge "$threshold_bytes" ] && echo "  warning large-archive >=${LARGE_MB}MB: verify ditto unpack duration against 300s deadline"
      if ! ditto -x -k "$f" "$t/x" >/dev/null 2>&1; then
        echo "  zip extract failed"
      else
        root="$t/x"
        app=$(find "$root" -maxdepth 2 -name '*.app' -type d | head -1)
        if [ -z "$app" ]; then echo "  no .app at the top of the archive"; else inspect_app "$app"; fi
      fi
      ;;
    *.pkg)
      echo "== $f"
      echo "  size-bytes=$size_bytes (${size_mb} MB)"
      [ "$size_bytes" -ge "$threshold_bytes" ] && echo "  warning large-archive >=${LARGE_MB}MB: verify unpack/install duration"
      inspect_pkg "$f" "$t"
      ;;
    *)
      echo "== $f: not a .dmg, .zip, or .pkg"
      rm -rf "$t"
      return 1
      ;;
  esac

  [ -d "$t/m" ] && hdiutil detach "$t/m" >/dev/null 2>&1
  rm -rf "$t"
}

extract_field() {
  local text="$1" key="$2" val
  val=$(printf '%s\n' "$text" | awk -v k="  $key=" 'index($0, k) == 1 { print substr($0, length(k) + 1); exit }')
  printf '%s' "${val:-<none>}"
}

if [ "${1:-}" = "--diff" ]; then
  if [ "$#" -ne 3 ]; then
    echo "Usage: $0 --diff <old-package> <new-package>" >&2
    exit 64
  fi
  old_f="$2"
  new_f="$3"
  out_old=$(inspect_one "$old_f") || { printf '%s\n' "$out_old"; exit 1; }
  out_new=$(inspect_one "$new_f") || { printf '%s\n' "$out_old"; printf '%s\n' "$out_new"; exit 1; }
  printf '%s\n' "$out_old"
  printf '%s\n' "$out_new"
  echo "== diff $old_f -> $new_f"
  old_id=$(extract_field "$out_old" CFBundleIdentifier)
  new_id=$(extract_field "$out_new" CFBundleIdentifier)
  old_team=$(extract_field "$out_old" TeamIdentifier)
  new_team=$(extract_field "$out_new" TeamIdentifier)
  old_short=$(extract_field "$out_old" CFBundleShortVersionString)
  new_short=$(extract_field "$out_new" CFBundleShortVersionString)
  old_build=$(extract_field "$out_old" CFBundleVersion)
  new_build=$(extract_field "$out_new" CFBundleVersion)
  old_arch=$(extract_field "$out_old" archs)
  new_arch=$(extract_field "$out_new" archs)
  old_feed=$(extract_field "$out_old" SUFeedURL)
  new_feed=$(extract_field "$out_new" SUFeedURL)

  [ "$old_id" != "$new_id" ] && echo "  CFBundleIdentifier: $old_id -> $new_id [WARN bundle-id-changed]" \
    || echo "  CFBundleIdentifier: $new_id (unchanged)"
  [ "$old_team" != "$new_team" ] && echo "  TeamIdentifier: $old_team -> $new_team [WARN team-id-changed]" \
    || echo "  TeamIdentifier: $new_team (unchanged)"
  echo "  CFBundleShortVersionString: $old_short -> $new_short"
  if [ "$old_short" != "$new_short" ] && [ "$old_build" != "<none>" ] && [ "$old_build" = "$new_build" ]; then
    echo "  CFBundleVersion: $old_build -> $new_build [WARN build-version-unchanged]"
  else
    echo "  CFBundleVersion: $old_build -> $new_build"
  fi
  [ "$old_arch" != "$new_arch" ] && echo "  archs: $old_arch -> $new_arch [WARN archs-changed]" \
    || echo "  archs: $new_arch (unchanged)"
  [ "$old_feed" != "$new_feed" ] && echo "  SUFeedURL: $old_feed -> $new_feed [WARN sparkle-feed-changed]" \
    || echo "  SUFeedURL: $new_feed (unchanged)"
  exit 0
fi

for f in "$@"; do
  inspect_one "$f" || true
done
