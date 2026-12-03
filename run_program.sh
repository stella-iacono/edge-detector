#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
    echo "Usage: ./run_program.sh directory" >&2
    exit 1
fi

input_dir=$1
if [[ ! -d "$input_dir" ]]; then
    echo "Error: not a directory: $input_dir" >&2
    exit 1
fi

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
gcc -std=c11 -Wall -Wextra -pthread \
    "$script_dir/edge_detector.c" -o "$script_dir/edge_detector"

shopt -s nullglob nocaseglob
files=("$input_dir"/*.ppm)
inputs=()
for file in "${files[@]}"; do
    if [[ ! $(basename -- "$file") =~ ^laplacian[0-9]+\.ppm$ ]]; then
        inputs+=("$file")
    fi
done

if [[ ${#inputs[@]} -eq 0 ]]; then
    echo "Error: no PPM images found in $input_dir" >&2
    exit 1
fi

"$script_dir/edge_detector" "${inputs[@]}"
