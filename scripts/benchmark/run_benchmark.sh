#!/usr/bin/env bash
################################################################################
# Project     : easy_TPU
# File        : run_benchmark.sh
# Author      : Bruno Spies
# Created     : 2026-12-12
# Description : Run all twelve RTL latency benchmarks sequentially.
################################################################################
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
ROOT="$PWD"
GHDL="${GHDL:-ghdl}"
FPGA_PART="${FPGA_PART:-xc7a100tcsg324-1}"
WORK="$ROOT/build/benchmark/ghdl"
OUT="$ROOT/reports/benchmark"
mkdir -p "$WORK" "$OUT"
exec 9>"$OUT/rtl_benchmark.lock"
flock -n 9 || { echo 'Benchmark already running' >&2; exit 1; }
command -v "$GHDL" >/dev/null
cd "$WORK"
"$GHDL" -a --std=08 \
    "$ROOT/src/pkg/tpu_pkg.vhd" \
    "$ROOT/src/compute/tpu_mac.vhd" \
    "$ROOT/src/compute/tpu_pe.vhd" \
    "$ROOT/src/compute/tpu_compute_array.vhd" \
    "$ROOT/src/memory/tpu_matrix_memory.vhd" \
    "$ROOT/src/memory/tpu_memory_bank.vhd" \
    "$ROOT/src/control/tpu_controller.vhd" \
    "$ROOT/src/TPU_top.vhd" \
    "$ROOT/tb/vhdl/tb_tpu_benchmark.vhd"
"$GHDL" -e --std=08 tb_tpu_benchmark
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
CSV="$OUT/rtl_benchmark_${FPGA_PART}.csv"
TMP="${CSV}.tmp"
rm -f "$CSV"
printf 'id,fpga_part,configuration,compute_cycles,load_cycles,read_cycles,ideal_cycles,mac_operations\n' > "$TMP"
for experiment in "${EXPERIMENTS[@]}"; do
    read -r id m n p dsp pe banks style <<< "$experiment"
    config="m${m}_n${n}_p${p}_w8_dsp${dsp}_pe${pe}_b${banks}_a-${style}_b-${style}_c-${style}"
    LOG="$OUT/rtl_${FPGA_PART}_${id}.log"
    echo "[RUN] $id $config"
    "$GHDL" -r --std=08 tb_tpu_benchmark \
        -gM="$m" -gN="$n" -gP="$p" -gDATA_WIDTH=8 \
        -gDSP_COUNT="$dsp" -gPARALLELISM="$pe" -gNUM_BANKS="$banks" \
        -gA_MEM_STYLE="$style" -gB_MEM_STYLE="$style" -gC_MEM_STYLE="$style" \
        --assert-level=error --stop-time=10ms > "$LOG" 2>&1 || { cat "$LOG"; exit 1; }
    grep -q 'ALL TPU BENCHMARK TESTS PASSED' "$LOG" || { cat "$LOG"; exit 1; }
    values=$(sed -n 's/.*BENCHMARK_CSV,\([0-9,]*\).*/\1/p' "$LOG")
    [[ "$values" =~ ^[0-9]+(,[0-9]+){4}$ ]] || { cat "$LOG"; exit 1; }
    printf '%s,%s,%s,%s\n' "$id" "$FPGA_PART" "$config" "$values" >> "$TMP"
    echo "[PASS] $id: $values"
done
mv "$TMP" "$CSV"
echo "[INFO] Results: $CSV"
echo 'ALL EASY_TPU RTL BENCHMARKS PASSED'
