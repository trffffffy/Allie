#!/bin/bash
# Prepare the SDK checkout used by Package.swift. Never replace a local checkout.
set -euo pipefail
cd "$(dirname "$0")/.."

for tool in git swift xcrun lipo; do
    command -v "$tool" >/dev/null || { echo "Missing required tool: $tool" >&2; exit 1; }
done

: "${ALLIE_SDK_URL:?Set ALLIE_SDK_URL to an SDK repository you have permission to use.}"
: "${ALLIE_SDK_REVISION:?Set ALLIE_SDK_REVISION to a full commit SHA.}"
if [[ ! "$ALLIE_SDK_REVISION" =~ ^[0-9a-fA-F]{40}$ ]]; then
    echo "ALLIE_SDK_REVISION must be a full 40-character commit SHA." >&2
    exit 1
fi
revision="$(printf '%s' "$ALLIE_SDK_REVISION" | tr '[:upper:]' '[:lower:]')"
destination="Extentiones/Alliekit-main"
if [ -e "$destination" ]; then
    if [ ! -d "$destination/.git" ] ||
       [ "$(git -C "$destination" rev-parse HEAD 2>/dev/null || true)" != "$revision" ] ||
       [ -n "$(git -C "$destination" status --porcelain 2>/dev/null || true)" ]; then
        echo "Existing $destination differs from the requested clean checkout. Move it aside yourself before retrying." >&2
        exit 1
    fi
else
    mkdir -p Extentiones
    temporary="$(mktemp -d "${TMPDIR:-/tmp}/allie-sdk.XXXXXX")"
    trap 'rm -rf "$temporary"' EXIT
    git clone --no-checkout "$ALLIE_SDK_URL" "$temporary/checkout"
    git -C "$temporary/checkout" checkout --detach "$revision"
    [ "$(git -C "$temporary/checkout" rev-parse HEAD)" = "$revision" ] || exit 1
    [ -f "$temporary/checkout/Package.swift" ] || { echo "SDK Package.swift is missing." >&2; exit 1; }
    mv "$temporary/checkout" "$destination"
fi
[ -f "$destination/Package.swift" ] || { echo "SDK Package.swift is missing." >&2; exit 1; }
echo "SDK ready at $destination ($revision)."
