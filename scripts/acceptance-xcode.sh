# Sourced by the signed GUI probes. Share compiler entries only. Every
# export gets its own project, resolved packages, DerivedData and signature.
acceptance_xcodebuild() {
    local staging="$1" dd="$2"
    shift 2
    local cache="$HOME/Library/Caches/duo-updater/acceptance-cas"
    local limit=2G parents=-p
    if [[ -n "${DUO_ACCEPTANCE_BUILD_ROOT:-}" ]]; then
        # Older base supervisors also run this script from the proposed head.
        # Validate before any fallback or creation, including cache-off runs.
        python3 - "$DUO_ACCEPTANCE_BUILD_ROOT" <<'PYTHON' || return 1
import os, stat, sys
from pathlib import Path
root = Path(sys.argv[1])
info = root.lstat()
if (not root.is_absolute() or not stat.S_ISDIR(info.st_mode)
        or info.st_uid != os.getuid() or info.st_mode & 0o077):
    sys.exit("Expected an absolute, private build directory owned by this user")
PYTHON
        cache="${DUO_ACCEPTANCE_BUILD_ROOT%/}/acceptance-cas"
        limit=6G
        parents=""
    fi
    local maps="" dir physical config dest physical_export
    local safe_path='^(/[A-Za-z0-9_.-]+)+$'
    physical_export=$(pwd -P)
    if [[ "${DUO_ACCEPTANCE_XCODE_CACHE:-1}" != 1 || -n "${XCODE_XCCONFIG_FILE:-}" ||
          ! "$cache" =~ $safe_path || ! "$staging" =~ $safe_path ||
          ! "$dd" =~ $safe_path || ! "$physical_export" =~ $safe_path || -L "$cache" ]] ||
       ! (umask 077 && mkdir $parents "$cache" 2>/dev/null || [[ -d "$cache" && ! -L "$cache" ]]) ||
       [[ ! -w "$cache" || ! -O "$cache" ]]; then
        xcodebuild "$@"
        return
    fi
    # Match the most specific prefix first. SwiftPM C module maps embed
    # the checkout path even when Xcode maps the project automatically.
    for dir in "$dd/SourcePackages" "$staging" "$PWD"; do
        case "$dir" in
            "$dd/SourcePackages") dest=/^duo-packages ;;
            "$staging") dest=/^duo-stage ;;
            *) dest=/^duo-export ;;
        esac
        physical="$physical_export${dir#"$PWD"}"
        maps+=" $physical=$dest"
        # The same temporary directory may appear as /var or /private/var.
        case "$physical" in
            /private/var/*|/private/tmp/*) maps+=" ${physical#/private}=$dest" ;;
        esac
    done
    config="$staging/acceptance-cache.xcconfig"
    cat > "$config" <<CONFIG
COMPILATION_CACHE_ENABLE_CACHING = YES
COMPILATION_CACHE_CAS_PATH = $cache
COMPILATION_CACHE_LIMIT_SIZE = $limit
SWIFT_ENABLE_PREFIX_MAPPING = YES
SWIFT_ENABLE_PROJECT_PREFIX_MAPPING = YES
SWIFT_OTHER_PREFIX_MAPPINGS =$maps
CLANG_ENABLE_PREFIX_MAPPING = YES
CLANG_ENABLE_PROJECT_PREFIX_MAPPING = YES
CLANG_OTHER_PREFIX_MAPPINGS =$maps
CONFIG
    xcodebuild -xcconfig "$config" "$@"
}
