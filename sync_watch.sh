#!/usr/bin/env bash
#
# sync_watch.sh - Synchronize TomTom GPS Watch:
#   1. Updates GPS QuickFix ephemeris data
#   2. Synchronizes watch time to local system time
#   3. Downloads latest activities and daily summaries
#   4. Converts activities to CSV, GPX, KML, and TCX formats
#

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Locate ttwatch and ttbincnv binaries
if [[ -x "${SCRIPT_DIR}/build/ttwatch" ]]; then
    TTWATCH="${SCRIPT_DIR}/build/ttwatch"
    TTBINCNV="${SCRIPT_DIR}/build/ttbincnv"
elif [[ -x "${SCRIPT_DIR}/ttwatch" ]]; then
    TTWATCH="${SCRIPT_DIR}/ttwatch"
    TTBINCNV="${SCRIPT_DIR}/ttbincnv"
elif command -v ttwatch &>/dev/null; then
    TTWATCH="$(command -v ttwatch)"
    TTBINCNV="$(command -v ttbincnv || true)"
else
    echo "Error: ttwatch executable not found in ${SCRIPT_DIR}/build or PATH." >&2
    exit 1
fi

# Check if watch is connected
echo "Checking for connected TomTom watch..."
DEVICES="$("$TTWATCH" --devices 2>/dev/null || true)"
if [[ -z "${DEVICES// }" ]]; then
    echo "Error: No TomTom watch detected. Please connect your watch via USB and try again." >&2
    exit 1
fi
echo "Connected device: ${DEVICES}"

# Ensure offline export formats are configured on the watch (csv, gpx, tcx, kml)
CURRENT_FORMATS="$("$TTWATCH" --get-formats 2>/dev/null || true)"
if [[ -z "${CURRENT_FORMATS// }" ]]; then
    echo "Configuring export formats (csv, gpx, tcx, kml) on watch..."
    "$TTWATCH" --set-formats="csv,gpx,tcx,kml"
fi

# Perform sync: update GPS, sync time, get activities and daily summaries
echo "Updating GPS fix, synchronizing time, and downloading activities..."
"$TTWATCH" --update-gps --get-activities --get-summaries --set-time "$@"

# Verification and fallback conversion for any .ttbin files missing format exports
STORE="${HOME}/ttwatch"
if [[ -d "$STORE" ]] && [[ -x "$TTBINCNV" ]]; then
    find "$STORE" -type f -name "*.ttbin" | while read -r ttbin_file; do
        dir="$(dirname "$ttbin_file")"
        base="$(basename "$ttbin_file" .ttbin)"
        if [[ ! -f "${dir}/${base}.gpx" ]] && [[ ! -f "${dir}/${base}.csv" ]]; then
            echo "Converting unconverted activity: $(basename "$ttbin_file")..."
            (cd "$dir" && "$TTBINCNV" -a "$(basename "$ttbin_file")" >/dev/null 2>&1 || true)
        fi
    done
fi

echo ""
echo "=== Synchronization Complete ==="
echo "Activity store: ${STORE}"
if [[ -d "$STORE" ]]; then
    LATEST_DIR="$(find "$STORE" -mindepth 2 -maxdepth 2 -type d -name "20*" | sort -r | head -n 1)"
    if [[ -n "$LATEST_DIR" ]]; then
        echo "Latest activity directory: $(basename "$(dirname "$LATEST_DIR")")/$(basename "$LATEST_DIR")"
        ls -lh "$LATEST_DIR" | awk 'NR>1 {printf "  %-30s %s\n", $9, $5}'
    fi
fi
