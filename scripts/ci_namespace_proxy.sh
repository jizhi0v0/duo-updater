#!/usr/bin/env bash
# Only the trusted mini PR path can request this unsigned build.
set -euo pipefail
umask 077
src=$PWD
scratch="$(mktemp -d "$RUNNER_TEMP/proxy.XXXXXXXX")"
cd "$scratch"
export HOME="$PWD" XDG_CONFIG_HOME="$PWD/config" NS_DO_NOT_UPDATE=true
ns() { ./nsc "$@" 2>>private.log; }
cleanup() {
    local failed=0
    if [[ -s instance ]]; then
        ns destroy "$(cat instance)" --force >>private.log || failed=1
    fi
    cd "$src"
    rm -rf "$scratch"
    if (( failed )); then
        echo "::warning::Namespace cleanup failed, relying on the instance deadline."
    fi
}
trap cleanup EXIT
fallback() {
    echo "::warning::$1 unavailable. Scheduling unsigned builds on mini."
    echo mode=fallback >> "$GITHUB_OUTPUT"
    exit 0
}

curl -fsSL --max-time 45 --retry 1 https://get.namespace.so/packages/nsc/v0.0.614/nsc_0.0.614_darwin_arm64.tar.gz -o cli.tgz || fallback "Namespace CLI"
echo '5903aef530647fada890688474478ff43c66790c4f83ee73d894e3feeef08a50  cli.tgz' | shasum -a 256 -c -
tar -xzf cli.tgz nsc
ns auth exchange-github-token >>private.log || fallback "Namespace federation"
ns create --machine_type macos/arm64:6x14 --selectors macos.version=27.x --duration 24m \
    --wait_timeout 2m --cidfile instance >>private.log || fallback "Namespace Mac (quota or capacity)"
id=$(cat instance)
test -n "$id"
# Only committed files, without checkout credentials or the mini's environment.
git -C "$src" archive --format=tar.gz "$GITHUB_SHA" |
    ns ssh -T "$id" 'mkdir build && cd build && tar -xzf -' || fallback "Source transfer"

# From this point a broken build or a lost result must fail the required check.
# shellcheck disable=SC2016 # HOME belongs to the remote Mac.
ns ssh -T "$id" 'set -e; cd build; xcodebuild -version
    export UNSIGNED_RELEASE_DD="$HOME/unsigned"
    bash scripts/unsigned-release-build.sh 2>&1' |
    tee build.log | awk '/^Xcode |^Build version |^Building .*signing disabled|^App and CLI unsigned Release builds passed[.]/ {print}
        /error:/ {print "build: " substr($0,1,400)}'
grep -Fxq 'App and CLI unsigned Release builds passed.' build.log
echo mode=remote >> "$GITHUB_OUTPUT"
