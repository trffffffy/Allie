#!/bin/bash
# Assemble the SDK framework used by the universal application bundle.
set -euo pipefail
cd "$(dirname "$0")/.."
sdk="$PWD/Packages/AllieKit"
[ -f "$sdk/Package.swift" ] || { echo "Embedded SDK missing at Packages/AllieKit." >&2; exit 1; }
mkdir -p build/SDK
temporary="$(mktemp -d "$PWD/build/SDK/.framework.XXXXXX")"
trap 'rm -rf "$temporary"' EXIT
framework="$temporary/DroppyKit.framework"
mkdir -p "$framework/Versions/A/Modules/DroppyKit.swiftmodule"
slices=()
for arch in x86_64 arm64; do
    triple="$arch-apple-macosx15.0"
    module_arch="$arch-apple-macos"
    scratch="$PWD/build/.sdk-$arch"
    swift build --package-path "$sdk" -c release --triple "$triple" --scratch-path "$scratch" \
        --target DroppyKit -Xswiftc -enable-library-evolution -Xswiftc -emit-module-interface
    bin="$(swift build --package-path "$sdk" -c release --triple "$triple" --scratch-path "$scratch" --show-bin-path)"
    objects=()
    if [ -f "$bin/DroppyKit.o" ]; then
        objects=("$bin/DroppyKit.o")
    elif [ -d "$bin/DroppyKit.build" ]; then
        while IFS= read -r object; do objects+=("$object"); done < <(find "$bin/DroppyKit.build" -type f -name '*.o' | sort)
    fi
    [ "${#objects[@]}" -gt 0 ] || { echo "No DroppyKit objects found in $bin" >&2; exit 1; }
    xcrun -sdk macosx swiftc -emit-library -target "$triple" -module-name DroppyKit \
        -Xlinker -install_name -Xlinker @rpath/DroppyKit.framework/Versions/A/DroppyKit \
        -o "$temporary/$arch.dylib" "${objects[@]}"
    slices+=("$temporary/$arch.dylib")

    mod_dir="$framework/Versions/A/Modules/DroppyKit.swiftmodule"
    if [ -d "$bin/Modules/DroppyKit.swiftmodule" ]; then
        cp -R "$bin/Modules/DroppyKit.swiftmodule/." "$mod_dir/"
    elif [ -f "$bin/Modules/DroppyKit.swiftmodule" ]; then
        cp "$bin/Modules/DroppyKit.swiftmodule" "$mod_dir/$module_arch.swiftmodule"
        [ -f "$bin/Modules/DroppyKit.swiftdoc" ] && cp "$bin/Modules/DroppyKit.swiftdoc" "$mod_dir/$module_arch.swiftdoc"
        [ -f "$bin/Modules/DroppyKit.swiftsourceinfo" ] && cp "$bin/Modules/DroppyKit.swiftsourceinfo" "$mod_dir/$module_arch.swiftsourceinfo"
        [ -f "$bin/Modules/DroppyKit.abi.json" ] && cp "$bin/Modules/DroppyKit.abi.json" "$mod_dir/$module_arch.abi.json"
        [ -f "$bin/DroppyKit.build/DroppyKit.swiftinterface" ] && cp "$bin/DroppyKit.build/DroppyKit.swiftinterface" "$mod_dir/$module_arch.swiftinterface"
        [ -f "$bin/DroppyKit.build/DroppyKit.private.swiftinterface" ] && cp "$bin/DroppyKit.build/DroppyKit.private.swiftinterface" "$mod_dir/$module_arch.private.swiftinterface"
    else
        echo "SDK module is missing in $bin/Modules." >&2
        exit 1
    fi
done
lipo -create "${slices[@]}" -output "$framework/Versions/A/DroppyKit"
ln -s A "$framework/Versions/Current"
ln -s Versions/Current/DroppyKit "$framework/DroppyKit"
ln -s Versions/Current/Modules "$framework/Modules"
lipo "$framework/DroppyKit" -verify_arch x86_64 arm64
# Only replace the generated framework after both slices have built.
rm -rf build/SDK/DroppyKit.framework
mv "$framework" build/SDK/DroppyKit.framework
