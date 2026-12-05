#!/bin/bash

set -euo pipefail

project_root="$(cd "$(dirname "$0")/.." && pwd)"
artwork_dir="$project_root/Artwork/Pet"
poses="$artwork_dir/key-poses.png"
frames_dir="$artwork_dir/Frames"
base_dir="$artwork_dir/BasePoses"
bundle_dir="$project_root/BAT/Resources"
openpets_package_dir="$artwork_dir/OpenPetsPackage/bat"

frame_width=192
frame_height=208
source_cell=418

if ! command -v magick >/dev/null 2>&1; then
    echo "ImageMagick is required (brew install imagemagick)." >&2
    exit 1
fi

if [[ ! -f "$poses" ]]; then
    echo "Missing key pose sheet: $poses" >&2
    exit 1
fi

mkdir -p "$frames_dir" "$base_dir" "$bundle_dir" "$openpets_package_dir"
find "$frames_dir" -type f -name '*.png' -delete
find "$base_dir" -type f -name '*.png' -delete

pose_names=(
    idle running-right running-left
    waving jumping failed
    waiting running review
)

for index in "${!pose_names[@]}"; do
    column=$((index % 3))
    row=$((index / 3))
    x=$((column * source_cell))
    y=$((row * source_cell))
    crop_height=$source_cell
    # The generated middle-row poses leave a few pixels of the next row's ear
    # tips above the mathematical grid line. Crop before that overlap.
    if ((row == 1)); then
        crop_height=382
    fi
    output="$base_dir/${pose_names[$index]}.png"

    magick "$poses" \
        -crop "${source_cell}x${crop_height}+${x}+${y}" +repage \
        -trim +repage \
        -resize '176x186>' \
        -bordercolor none -border 0x8 \
        -background none -gravity south -extent "${frame_width}x${frame_height}" \
        "$output"
done

render_frame() {
    local state="$1"
    local frame="$2"
    local scale="$3"
    local angle="$4"
    local lift="$5"
    local output="$frames_dir/${state}-$(printf '%02d' "$frame").png"

    magick "$base_dir/$state.png" \
        -background none -gravity center \
        -resize "${scale}%" \
        -rotate "$angle" \
        -gravity south -extent "${frame_width}x${frame_height}" \
        "$output"

    if ((lift > 0)); then
        magick "$output" \
            -background none -gravity south -splice "0x${lift}" \
            -gravity north -chop "0x${lift}" \
            "$output"
    fi
}

# Subtle loops derived from each identity-locked key pose. Window movement can
# later be layered on top of the running rows without changing this atlas.
idle_scales=(100 99 98 99 100 101)
idle_lifts=(0 1 2 1 0 0)
for index in "${!idle_scales[@]}"; do
    render_frame idle "$index" "${idle_scales[$index]}" 0 "${idle_lifts[$index]}"
done

run_angles=(-2 1 2 -1 -2 1 2 -1)
run_lifts=(0 5 9 4 0 5 9 4)
for state in running-right running-left; do
    for index in "${!run_angles[@]}"; do
        angle="${run_angles[$index]}"
        if [[ "$state" == "running-left" ]]; then
            angle=$((-angle))
        fi
        render_frame "$state" "$index" 100 "$angle" "${run_lifts[$index]}"
    done
done

wave_angles=(-2 1 3 0)
wave_lifts=(0 2 3 1)
for index in "${!wave_angles[@]}"; do
    render_frame waving "$index" 100 "${wave_angles[$index]}" "${wave_lifts[$index]}"
done

jump_scales=(98 100 103 100 98)
jump_lifts=(0 10 20 10 0)
for index in "${!jump_scales[@]}"; do
    render_frame jumping "$index" "${jump_scales[$index]}" 0 "${jump_lifts[$index]}"
done

failed_scales=(100 99 98 98 99 100 100 100)
failed_angles=(0 -1 -2 -2 -1 0 1 0)
for index in "${!failed_scales[@]}"; do
    render_frame failed "$index" "${failed_scales[$index]}" "${failed_angles[$index]}" 0
done

waiting_scales=(100 100 99 99 100 101)
waiting_angles=(0 -1 -2 -1 0 1)
for index in "${!waiting_scales[@]}"; do
    render_frame waiting "$index" "${waiting_scales[$index]}" "${waiting_angles[$index]}" 0
done

working_scales=(100 101 100 99 100 101)
working_lifts=(0 3 1 0 2 4)
for index in "${!working_scales[@]}"; do
    render_frame running "$index" "${working_scales[$index]}" 0 "${working_lifts[$index]}"
done

review_scales=(100 99 99 100 101 100)
review_angles=(0 -1 -2 -1 0 1)
for index in "${!review_scales[@]}"; do
    render_frame review "$index" "${review_scales[$index]}" "${review_angles[$index]}" 0
done

magick -size "${frame_width}x${frame_height}" canvas:none "$frames_dir/blank.png"

states=(idle running-right running-left waving jumping failed waiting running review)
frame_counts=(6 8 8 4 5 8 6 6 6)
row_files=()

for row in "${!states[@]}"; do
    state="${states[$row]}"
    count="${frame_counts[$row]}"
    cells=()

    for ((column = 0; column < 8; column++)); do
        if ((column < count)); then
            cells+=("$frames_dir/${state}-$(printf '%02d' "$column").png")
        else
            cells+=("$frames_dir/blank.png")
        fi
    done

    row_file="$frames_dir/row-$(printf '%02d' "$row").png"
    magick "${cells[@]}" +append "$row_file"
    row_files+=("$row_file")
done

magick "${row_files[@]}" -append "$artwork_dir/spritesheet.png"
magick "$artwork_dir/spritesheet.png" -define webp:lossless=true "$artwork_dir/spritesheet.webp"
magick -delay 92 \
    "$frames_dir/idle-00.png" \
    "$frames_dir/idle-01.png" \
    "$frames_dir/idle-02.png" \
    "$frames_dir/idle-03.png" \
    "$frames_dir/idle-04.png" \
    "$frames_dir/idle-05.png" \
    -loop 0 "$artwork_dir/idle-preview.gif"
cp "$artwork_dir/spritesheet.webp" "$bundle_dir/pet-spritesheet.webp"
cp "$artwork_dir/spritesheet.webp" "$openpets_package_dir/spritesheet.webp"

echo "Built $artwork_dir/spritesheet.webp (1536x1872, 57 populated frames)."
