#!/bin/zsh

# Renders Support/SpaceLensIcon.svg to the 1024-pixel PNG that
# Scripts/package_app.sh turns into SpaceLens.icns. Only needed after editing
# the SVG. Requires rsvg-convert (Homebrew librsvg).

set -euo pipefail

project_dir="${0:A:h:h}"
source_svg="$project_dir/Support/SpaceLensIcon.svg"
output_png="${1:-$project_dir/Support/SpaceLensIcon.png}"

if ! command -v rsvg-convert >/dev/null; then
    echo "error: rsvg-convert is required; install it with 'brew install librsvg'." >&2
    exit 1
fi

rsvg-convert --width 1024 --height 1024 --output "$output_png" "$source_svg"
echo "Rendered $output_png" >&2
