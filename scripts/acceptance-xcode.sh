# Sourced by the signed GUI probes. Share compiler entries only. Every
# export gets its own project, resolved packages, DerivedData and signature.
acceptance_xcodebuild() {
    local staging="$1" dd="$2"
    shift 2
    local cache="$HOME/Library/Caches/duo-updater/acceptance-cas"
    local limit=2G
    if [[ -n "${DUO_ACCEPTANCE_BUILD_ROOT:-}" ]]; then
        cache="${DUO_ACCEPTANCE_BUILD_ROOT%/}/acceptance-cas"
        limit=6G
    fi
    local maps="" dir physical config dest physical_export
    local safe_path='^(/[A-Za-z0-9_.-]+)+$'
    physical_export=$(pwd -P)
    if [[ "${DUO_ACCEPTANCE_XCODE_CACHE:-1}" != 1 || -n "${XCODE_XCCONFIG_FILE:-}" ||
          ! "$cache" =~ $safe_path || ! "$staging" =~ $safe_path ||
          ! "$dd" =~ $safe_path || ! "$physical_export" =~ $safe_path || -L "$cache" ]] ||
       ! (umask 077 && mkdir -p "$cache") || [[ ! -w "$cache" || ! -O "$cache" ]]; then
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
