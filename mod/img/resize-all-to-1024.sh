#!/usr/bin/env bash
# mod/img/resize-all-to-1024.sh — 57u44 `img resize-all-to-1024`: saves EXIF
# metadata and resizes images in a directory to 1024px wide copies.
#
# Requires convert (ImageMagick) and exiftool.

# _img_resize_all_to_1024_usage — prints usage for `img resize-all-to-1024`.
_img_resize_all_to_1024_usage() {
    cat >&2 <<'EOF'
usage: img resize-all-to-1024 [dir] [options]

For each image (*.jpg, *.jpeg, *.png, *.webp, case-insensitive upper/lower,
skipping *-1024.<ext> and images whose output already exists) in dir
(default "."), writes <file>.exif.txt via exiftool and <name>-1024.<ext>
via `convert <file> -resize 1024 <name>-1024.<ext>`.

options:
      --rmo, --remove-original  remove each original file after converting
      --dry-run                 show what would be done without modifying files
  -h, --help                    show this help
EOF
}

# _img_resize_all_to_1024_complete PREV CUR — Tab-completion for
# `img resize-all-to-1024`.
_img_resize_all_to_1024_complete() {
    printf '%s\n' --rmo --remove-original --dry-run -h --help
}

# img_resize_all_to_1024 [DIR] [OPTIONS...] — dumps EXIF metadata and creates
# 1024px-wide copies (<name>-1024.<ext>) for images in DIR (default ".").
img_resize_all_to_1024() {
    local dir="." dir_set=0 remove_original=0 dry_run=0 parse_opts=1
    local tool work_dir display_prefix file base stem ext display
    local out_base out_file out_display found=0 failed=0 had_exif

    while (( $# > 0 )); do
        if (( parse_opts )); then
            case "$1" in
                -h|--help)
                    _img_resize_all_to_1024_usage
                    return 0
                    ;;
                --rmo|--remove-original)
                    remove_original=1
                    shift
                    continue
                    ;;
                --dry-run)
                    dry_run=1
                    shift
                    continue
                    ;;
                --)
                    parse_opts=0
                    shift
                    continue
                    ;;
                -*)
                    echo "57u44: unknown option: $1" >&2
                    _img_resize_all_to_1024_usage
                    return 1
                    ;;
            esac
        fi

        if (( dir_set == 0 )); then
            dir="$1"
            dir_set=1
        else
            _img_resize_all_to_1024_usage
            return 1
        fi
        shift
    done

    if [[ -z "$dir" ]]; then
        echo "57u44: directory path cannot be empty" >&2
        return 1
    fi

    if [[ ! -d "$dir" ]]; then
        echo "57u44: directory not found: $dir" >&2
        return 1
    fi

    if (( dry_run == 0 )); then
        for tool in convert exiftool; do
            if ! command -v "$tool" >/dev/null 2>&1; then
                echo "57u44: $tool not found" >&2
                return 1
            fi
        done
    fi

    while [[ "$dir" == */ && "$dir" != "/" ]]; do
        dir="${dir%/}"
    done

    if [[ "$dir" == "." ]]; then
        work_dir="./"
        display_prefix=""
    elif [[ "$dir" == "/" ]]; then
        work_dir="/"
        display_prefix="/"
    else
        if [[ "$dir" == -* ]]; then
            work_dir="./${dir}/"
        else
            work_dir="${dir}/"
        fi
        display_prefix="${dir}/"
    fi

    echo "started (dir=$dir, remove_original=$remove_original)"

    for file in \
        "$work_dir"*.jpg "$work_dir"*.jpeg "$work_dir"*.png "$work_dir"*.webp \
        "$work_dir"*.JPG "$work_dir"*.JPEG "$work_dir"*.PNG "$work_dir"*.WEBP; do
        [[ -f "$file" ]] || continue
        base="${file#"$work_dir"}"
        stem="${base%.*}"
        [[ "$stem" == *-1024 ]] && continue
        ext="${base##*.}"
        out_base="${stem}-1024.${ext}"
        out_file="${work_dir}${out_base}"
        out_display="${display_prefix}${out_base}"
        found=1

        display="${display_prefix}${base}"
        if [[ -e "$out_file" || -L "$out_file" ]]; then
            echo "skipping (already exists): $out_display"
            continue
        fi

        echo "path: $display"

        if (( dry_run == 1 )); then
            echo "[dry-run] exiftool $display > $display.exif.txt"
            echo "[dry-run] convert $display -resize 1024 $out_display"
            (( remove_original == 1 )) && echo "[dry-run] rm -- $display"
            continue
        fi

        had_exif=0
        [[ -e "${file}.exif.txt" ]] && had_exif=1
        if ! exiftool "$file" > "${file}.exif.txt"; then
            (( had_exif == 0 )) && rm -f -- "${file}.exif.txt"
            echo "57u44: exiftool failed: $display" >&2
            failed=1
            continue
        fi

        if ! convert "$file" -resize 1024 "$out_file"; then
            echo "57u44: convert failed: $display" >&2
            failed=1
            continue
        fi

        if (( remove_original == 1 )); then
            if ! rm -- "$file"; then
                echo "57u44: failed to remove original: $display" >&2
                failed=1
                continue
            fi
            echo "removed original: $display"
        fi

        echo "done: $out_display"
    done

    (( found == 0 )) && echo "no image files found"
    echo "ended"

    return "$failed"
}

cmd_register "img resize-all-to-1024" img_resize_all_to_1024 "[dir] [options]" "resize images to 1024px wide and save EXIF metadata"
cmd_complete "img resize-all-to-1024" _img_resize_all_to_1024_complete
