#!/bin/bash
# Assemble the AllieKit SDK framework for x86_64, arm64, or universal (default).
set -euo pipefail
cd "$(dirname "$0")/.."

ARCH_MODE="universal"
while [ $# -gt 0 ]; do
    case "$1" in
        --arch)
            ARCH_MODE="${2:-}"
            shift 2
            ;;
        --arch=*)
            ARCH_MODE="${1#--arch=}"
            shift
            ;;
        *)
            echo "Unknown option: $1 (expected --arch x86_64|arm64|universal)" >&2
            exit 1
            ;;
    esac
done

case "$ARCH_MODE" in
    x86_64|intel) ARCHS=("x86_64") ;;
    arm64|silicon|apple-silicon) ARCHS=("arm64") ;;
    universal) ARCHS=("x86_64" "arm64") ;;
    *)
        echo "Unsupported --arch value: $ARCH_MODE (use x86_64, arm64, or universal)" >&2
        exit 1
        ;;
esac

sdk="$PWD/Packages/AllieKit"
[ -f "$sdk/Package.swift" ] || { echo "Embedded SDK missing at Packages/AllieKit." >&2; exit 1; }
mkdir -p build/SDK
temporary="$(mktemp -d "$PWD/build/SDK/.framework.XXXXXX")"
trap 'rm -rf "$temporary"' EXIT
framework="$temporary/AllieKit.framework"
mkdir -p "$framework/Versions/A/Modules/AllieKit.swiftmodule"
slices=()
for arch in "${ARCHS[@]}"; do
    triple="$arch-apple-macosx15.0"
    module_arch="$arch-apple-macos"
    scratch="$PWD/build/.sdk-$arch"
    swift build --package-path "$sdk" -c release --triple "$triple" --scratch-path "$scratch" \
        --target AllieKit -Xswiftc -enable-library-evolution -Xswiftc -emit-module-interface
    bin="$(swift build --package-path "$sdk" -c release --triple "$triple" --scratch-path "$scratch" --show-bin-path)"
    objects=()
    if [ -f "$bin/AllieKit.o" ]; then
        objects=("$bin/AllieKit.o")
    elif [ -d "$bin/AllieKit.build" ]; then
        while IFS= read -r object; do objects+=("$object"); done < <(find "$bin/AllieKit.build" -type f -name '*.o' | sort)
    fi
    [ "${#objects[@]}" -gt 0 ] || { echo "No AllieKit objects found in $bin" >&2; exit 1; }
    xcrun -sdk macosx swiftc -emit-library -target "$triple" -module-name AllieKit \
        -Xlinker -install_name -Xlinker @rpath/AllieKit.framework/Versions/A/AllieKit \
        -o "$temporary/$arch.dylib" "${objects[@]}"
    slices+=("$temporary/$arch.dylib")

    mod_dir="$framework/Versions/A/Modules/AllieKit.swiftmodule"
    if [ -d "$bin/Modules/AllieKit.swiftmodule" ]; then
        cp -R "$bin/Modules/AllieKit.swiftmodule/." "$mod_dir/"
    elif [ -f "$bin/Modules/AllieKit.swiftmodule" ]; then
        cp "$bin/Modules/AllieKit.swiftmodule" "$mod_dir/$module_arch.swiftmodule"
        [ -f "$bin/Modules/AllieKit.swiftdoc" ] && cp "$bin/Modules/AllieKit.swiftdoc" "$mod_dir/$module_arch.swiftdoc"
        [ -f "$bin/Modules/AllieKit.swiftsourceinfo" ] && cp "$bin/Modules/AllieKit.swiftsourceinfo" "$mod_dir/$module_arch.swiftsourceinfo"
        [ -f "$bin/Modules/AllieKit.abi.json" ] && cp "$bin/Modules/AllieKit.abi.json" "$mod_dir/$module_arch.abi.json"
        [ -f "$bin/AllieKit.build/AllieKit.swiftinterface" ] && cp "$bin/AllieKit.build/AllieKit.swiftinterface" "$mod_dir/$module_arch.swiftinterface"
        [ -f "$bin/AllieKit.build/AllieKit.private.swiftinterface" ] && cp "$bin/AllieKit.build/AllieKit.private.swiftinterface" "$mod_dir/$module_arch.private.swiftinterface"
    else
        echo "SDK module is missing in $bin/Modules." >&2
        exit 1
    fi
done
lipo -create "${slices[@]}" -output "$framework/Versions/A/AllieKit"
ln -s A "$framework/Versions/Current"
ln -s Versions/Current/AllieKit "$framework/AllieKit"
ln -s Versions/Current/Modules "$framework/Modules"
lipo "$framework/AllieKit" -verify_arch "${ARCHS[@]}"
# Only replace the generated framework after the requested slice(s) have built.
rm -rf build/SDK/AllieKit.framework
mv "$framework" build/SDK/AllieKit.framework
