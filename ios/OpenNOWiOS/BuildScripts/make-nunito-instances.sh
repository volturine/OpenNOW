#!/usr/bin/env bash
# Regenerates the static Nunito instances bundled with the iOS app from the desktop's variable
# font. Run once by hand when the variable font changes; the build never runs it.
#
# Static files are used instead of named instances of the variable font because the app's
# deployment target (iOS 16.4) could not be checked for named-instance lookup.
#
# Requires uv (https://docs.astral.sh/uv/). fonttools is pinned so reruns give the same output.
set -euo pipefail

FONTTOOLS_VERSION="4.55.3"

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "$script_dir/../../.." && pwd)"
source_font="$repo_root/opennow-qt/res/fonts/Nunito-Variable.ttf"
output_dir="$repo_root/ios/OpenNOWiOS/OpenNOWiOS/Fonts"

if [[ ! -f "$source_font" ]]; then
    echo "Missing $source_font" >&2
    exit 1
fi

mkdir -p "$output_dir"

for pair in "600:SemiBold" "700:Bold" "800:ExtraBold" "900:Black"; do
    weight="${pair%%:*}"
    style="${pair##*:}"
    uvx --from "fonttools==$FONTTOOLS_VERSION" fonttools varLib.instancer \
        --update-name-table \
        --output "$output_dir/Nunito-$style.ttf" \
        "$source_font" "wght=$weight"
done

cp "$repo_root/opennow-qt/res/fonts/IBMPlexMono-Medium.ttf" "$output_dir/IBMPlexMono-Medium.ttf"
cp "$repo_root/opennow-qt/res/fonts/IBMPlexMono-Bold.ttf" "$output_dir/IBMPlexMono-Bold.ttf"

echo "Wrote static fonts to $output_dir"
