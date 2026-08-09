#!/usr/bin/env bash
# Generate banner, rounded banner, square, rounded square, and circle icon
# variants from the source logo images (logo-dark.svg and logo-light.svg).
# Re-run this script after editing either source file. Generated files are
# written to dist/, replacing whatever was produced by the previous run.
set -euo pipefail
cd "$(dirname "$0")"

output_directory="dist"

# Canvas size, in pixels, for each icon shape below. Edit these to resize a
# generated icon. The rounded square also needs a corner radius.
banner_canvas_width=1000
banner_canvas_height=120
banner_corner_radius=12

square_canvas_width=200
square_canvas_height=200

rounded_square_canvas_width=200
rounded_square_canvas_height=200
rounded_square_corner_radius=20

circle_canvas_width=200
circle_canvas_height=200

# Fraction of the canvas's shorter side that the logo occupies once centered.
logo_size_ratio=0.75

mkdir -p "$output_directory"
rm -f "$output_directory"/*.svg

render_icon() {
  local source_file=$1 background_color=$2 output_name=$3 shape_name=$4
  local canvas_width=$5 canvas_height=$6

  # Markup of the source logo, without its outer <svg> tag, so it can be
  # nested inside the new canvas.
  local logo_markup
  logo_markup=$(sed -n '/<svg/,/<\/svg>/p' "$source_file" | sed '1d;$d')

  # Original width and height of the logo, read from its viewBox attribute.
  # Used to center and scale the logo on the new canvas.
  local logo_width logo_height
  logo_width=$(grep -o 'viewBox="[^"]*"' "$source_file" | cut -d'"' -f2 | awk '{print $3}')
  logo_height=$(grep -o 'viewBox="[^"]*"' "$source_file" | cut -d'"' -f2 | awk '{print $4}')

  local scale translate_x translate_y
  scale=$(awk -v canvas_width="$canvas_width" -v canvas_height="$canvas_height" \
    -v logo_width="$logo_width" -v logo_height="$logo_height" -v ratio="$logo_size_ratio" \
    'BEGIN {
      shorter_canvas_side = (canvas_width < canvas_height) ? canvas_width : canvas_height
      longer_logo_side = (logo_width > logo_height) ? logo_width : logo_height
      print (shorter_canvas_side * ratio) / longer_logo_side
    }')
  translate_x=$(awk -v canvas_width="$canvas_width" -v logo_width="$logo_width" -v scale="$scale" \
    'BEGIN { print canvas_width / 2 - (logo_width / 2) * scale }')
  translate_y=$(awk -v canvas_height="$canvas_height" -v logo_height="$logo_height" -v scale="$scale" \
    'BEGIN { print canvas_height / 2 - (logo_height / 2) * scale }')

  local background_shape
  case "$shape_name" in
    banner|square)
      background_shape="<rect width=\"$canvas_width\" height=\"$canvas_height\" fill=\"$background_color\"/>"
      ;;
    banner-rounded)
      background_shape="<rect width=\"$canvas_width\" height=\"$canvas_height\" rx=\"$banner_corner_radius\" ry=\"$banner_corner_radius\" fill=\"$background_color\"/>"
      ;;
    rounded)
      background_shape="<rect width=\"$canvas_width\" height=\"$canvas_height\" rx=\"$rounded_square_corner_radius\" ry=\"$rounded_square_corner_radius\" fill=\"$background_color\"/>"
      ;;
    circle)
      background_shape="<circle cx=\"$((canvas_width / 2))\" cy=\"$((canvas_height / 2))\" r=\"$((canvas_width / 2))\" fill=\"$background_color\"/>"
      ;;
  esac

  cat > "$output_directory/${output_name}-${shape_name}.svg" <<ICON
<?xml version="1.0" encoding="UTF-8"?>
<svg xmlns="http://www.w3.org/2000/svg" version="1.1" width="${canvas_width}px" height="${canvas_height}px" viewBox="0 0 $canvas_width $canvas_height">
  $background_shape
  <g transform="translate($translate_x,$translate_y) scale($scale)">
$logo_markup
  </g>
</svg>
ICON
}

render_icon logo-dark.svg  "#FFEE00" logo-dark  banner         "$banner_canvas_width"         "$banner_canvas_height"
render_icon logo-dark.svg  "#FFEE00" logo-dark  banner-rounded "$banner_canvas_width"         "$banner_canvas_height"
render_icon logo-dark.svg  "#FFEE00" logo-dark  square         "$square_canvas_width"         "$square_canvas_height"
render_icon logo-dark.svg  "#FFEE00" logo-dark  rounded        "$rounded_square_canvas_width" "$rounded_square_canvas_height"
render_icon logo-dark.svg  "#FFEE00" logo-dark  circle         "$circle_canvas_width"         "$circle_canvas_height"

render_icon logo-light.svg "#000814" logo-light banner         "$banner_canvas_width"         "$banner_canvas_height"
render_icon logo-light.svg "#000814" logo-light banner-rounded "$banner_canvas_width"         "$banner_canvas_height"
render_icon logo-light.svg "#000814" logo-light square         "$square_canvas_width"         "$square_canvas_height"
render_icon logo-light.svg "#000814" logo-light rounded        "$rounded_square_canvas_width" "$rounded_square_canvas_height"
render_icon logo-light.svg "#000814" logo-light circle         "$circle_canvas_width"         "$circle_canvas_height"

echo "Generated $(ls "$output_directory" | wc -l) icons in $output_directory/"
