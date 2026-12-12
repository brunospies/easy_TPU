#!/usr/bin/env bash
################################################################################
# Project     : easy_TPU
# File        : run_implementations.sh
# Author      : Bruno Spies
# Created     : 2026-12-12
#
# Description :
#   Runs the implementation experiment suite sequentially, skipping completed
#   configurations and stopping on the first failure.
################################################################################
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd -- "$SCRIPT_DIR/../.." && pwd)"
cd "$ROOT_DIR"

FPGA_PART="${FPGA_PART:-xc7a100tcsg324-1}"
VIVADO_JOBS="${VIVADO_JOBS:-2}"
VIVADO="${VIVADO:-vivado}"
SYNTH_DIR="$ROOT_DIR/reports/synthesis/$FPGA_PART"
REPORT_DIR="$ROOT_DIR/reports/implementation/$FPGA_PART"
LOG_DIR="$ROOT_DIR/reports/benchmark"
FORCE=0

case "${1:-}" in
    '') ;;
    --force) FORCE=1 ;;
    *) echo "Usage: $0 [--force]" >&2; exit 2 ;;
esac
if (( $# > 1 )); then exit 2; fi

command -v "$VIVADO" >/dev/null || { echo '[ERROR] Vivado not found.' >&2; exit 1; }
command -v flock >/dev/null || { echo '[ERROR] flock not found.' >&2; exit 1; }
mkdir -p "$LOG_DIR"
exec 9>"$LOG_DIR/synthesis.lock"
flock -n 9 || { echo '[ERROR] A synthesis or implementation campaign is running.' >&2; exit 1; }

STAMP="$(date +%Y%m%d_%H%M%S)_$$"
LOG_FILE="$LOG_DIR/implementation_${STAMP}.log"
STATUS_FILE="$LOG_DIR/implementation_${STAMP}.csv"
exec > >(tee -a "$LOG_FILE") 2>&1
printf 'id,configuration,status,elapsed_seconds\n' > "$STATUS_FILE"

# ID M N P DSP_COUNT PARALLELISM NUM_BANKS MEM_STYLE
EXPERIMENTS=(
    'S01 4 4 4 4 2 4 auto'
    'S02 8 8 8 4 2 4 auto'
    'S03 16 16 16 4 2 4 auto'
    'S04 16 16 16 1 1 4 auto'
    'S05 16 16 16 8 2 4 auto'
    'S06 16 16 16 10 2 4 auto'
    'S07 16 16 16 4 1 4 auto'
    'S08 16 16 16 4 4 4 auto'
    'S09 16 16 16 4 2 8 auto'
    'S10 16 16 16 4 2 4 block'
    'S11 16 16 16 4 2 4 distributed'
    'S12 16 16 16 4 2 4 registers'
)

# Validate every input before starting the campaign.
for experiment in "${EXPERIMENTS[@]}"; do
    read -r id m n p dsp pe banks style <<< "$experiment"
    config="m${m}_n${n}_p${p}_w8_dsp${dsp}_pe${pe}_b${banks}_a-${style}_b-${style}_c-${style}"
    source="$SYNTH_DIR/$config"
    if [[ ! -f "$source/SUCCESS" || ! -s "$source/summary.csv" || ! -s "$source/synthesized.dcp" ]]; then
        echo "[ERROR] Missing successful synthesis for $id: $source"
        printf '%s,%s,MISSING_INPUT,0\n' "$id" "$config" >> "$STATUS_FILE"
        exit 1
    fi
done

completed=0
skipped=0
campaign_start=$SECONDS
printf '[INFO] Campaign started: %s\n' "$(date)"
printf '[INFO] Expected FPGA: %s\n' "$FPGA_PART"
printf '[INFO] Log: %s\n' "$LOG_FILE"

for experiment in "${EXPERIMENTS[@]}"; do
    read -r id m n p dsp pe banks style <<< "$experiment"
    config="m${m}_n${n}_p${p}_w8_dsp${dsp}_pe${pe}_b${banks}_a-${style}_b-${style}_c-${style}"
    result="$REPORT_DIR/$config"
    printf '\n========== %s: %s ==========\n' "$id" "$config"

    if [[ "$FORCE" == 0 && -f "$result/SUCCESS" && -s "$result/summary.csv" && -s "$result/routed.dcp" && "$result/SUCCESS" -nt "$SYNTH_DIR/$config/synthesized.dcp" && "$result/SUCCESS" -nt "$SYNTH_DIR/$config/SUCCESS" ]]; then
        echo '[SKIP] Existing successful implementation.'
        printf '%s,%s,SKIPPED,0\n' "$id" "$config" >> "$STATUS_FILE"
        skipped=$((skipped + 1))
        continue
    fi

    started=$SECONDS
    if make --no-print-directory -j1 vivado-impl \
        M="$m" N="$n" P="$p" DATA_WIDTH=8 \
        DSP_COUNT="$dsp" PARALLELISM="$pe" NUM_BANKS="$banks" \
        A_MEM_STYLE="$style" B_MEM_STYLE="$style" C_MEM_STYLE="$style" \
        FPGA_PART="$FPGA_PART" VIVADO="$VIVADO" VIVADO_JOBS="$VIVADO_JOBS"; then
        if [[ ! -f "$result/SUCCESS" || ! -s "$result/summary.csv" || ! -s "$result/routed.dcp" ]]; then
            printf '%s,%s,MISSING_OUTPUT,%s\n' "$id" "$config" "$((SECONDS-started))" >> "$STATUS_FILE"
            echo '[ERROR] Expected outputs missing. Check the FPGA part and implementation logs.'
            exit 1
        fi
    else
        rc=$?
        printf '%s,%s,FAILED,%s\n' "$id" "$config" "$((SECONDS-started))" >> "$STATUS_FILE"
        echo "[ERROR] $id failed (exit $rc). Campaign stopped."
        exit "$rc"
    fi

    elapsed=$((SECONDS-started))
    printf '%s,%s,PASSED,%s\n' "$id" "$config" "$elapsed" >> "$STATUS_FILE"
    completed=$((completed + 1))
    printf '[PASS] %s completed in %s seconds.\n' "$id" "$elapsed"
done

printf '\n[INFO] New implementations: %s\n[INFO] Skipped: %s\n' "$completed" "$skipped"
printf '[INFO] Total elapsed: %s seconds\n' "$((SECONDS-campaign_start))"
printf '[INFO] Status CSV: %s\n' "$STATUS_FILE"
echo 'ALL EASY_TPU IMPLEMENTATION EXPERIMENTS COMPLETED'
