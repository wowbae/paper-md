#!/bin/bash
# Apple Silicon development builds. Regenerate locally before opening the package.
set -euo pipefail
cd "$(dirname "$0")"
version=1.9.7
sha256=1a4fbe7589e814777ae76b64734ad80f4ecad22cd33a22682a2aaea4ae5375e7
work=$(mktemp -d "${TMPDIR:-/tmp}/papergit.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
curl -fsSL --retry 2 "https://codeload.github.com/libgit2/libgit2/tar.gz/refs/tags/v$version" -o "$work/git.tar.gz"
echo "$sha256  $work/git.tar.gz" | shasum -a 256 -c -
tar -xzf "$work/git.tar.gz" -C "$work"
src="$work/libgit2-$version"
printf 'module CLibgit2 { header "git2.h" export * }\n' > "$src/include/module.modulemap"
args=()
for sdk in macosx iphoneos iphonesimulator; do
    platform=(-DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_DEPLOYMENT_TARGET=18.0)
    if [[ "$sdk" == macosx ]]; then platform=(-DCMAKE_OSX_DEPLOYMENT_TARGET=15.0); fi
    cmake -S "$src" -B "$work/$sdk" -DCMAKE_OSX_SYSROOT="$sdk" "${platform[@]}" \
        -DBUILD_SHARED_LIBS=OFF -DBUILD_TESTS=OFF -DBUILD_CLI=OFF -DBUILD_EXAMPLES=OFF \
        -DUSE_HTTPS=SecureTransport -DUSE_SSH=OFF -DREGEX_BACKEND=builtin -DUSE_BUNDLED_ZLIB=ON \
        -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_POLICY_VERSION_MINIMUM=3.5
    cmake --build "$work/$sdk" --parallel 6
    args+=(-library "$work/$sdk/libgit2.a" -headers "$src/include")
done
xcodebuild -create-xcframework "${args[@]}" -output "$work/CLibgit2.xcframework"
cp "$src/COPYING" "$work/CLibgit2.xcframework/"
if [[ -e CLibgit2.xcframework ]]; then mv CLibgit2.xcframework "$work/old"; fi
mv "$work/CLibgit2.xcframework" .
