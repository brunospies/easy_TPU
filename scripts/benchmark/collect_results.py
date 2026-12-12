#!/usr/bin/env python3
################################################################################
# Project     : easy_TPU
# File        : collect_results.py
# Author      : Bruno Spies
# Created     : 2026-12-12
# Description : Merge RTL, synthesis and routed implementation results.
################################################################################
import argparse
import csv
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--part', default='xc7a100tcsg324-1')
args = parser.parse_args()
reports = ROOT / 'reports'
out = reports / 'benchmark'


def read_rows(path):
    with path.open(newline='') as handle:
        return list(csv.DictReader(handle))


def physical(stage, row):
    directory = reports / stage / args.part / row['configuration']
    if not (directory / 'SUCCESS').is_file():
        raise SystemExit(f'Missing successful {stage}: {directory}')
    records = read_rows(directory / 'summary.csv')
    if len(records) != 1:
        raise SystemExit(f'Expected one result: {directory}')
    result = records[0]
    for key in ('configuration', 'fpga_part'):
        if result[key] != row[key]:
            raise SystemExit(f'Mismatched {key}: {directory}')
    if stage == 'implementation':
        source = reports / 'synthesis' / args.part / row['configuration'] / 'synthesized.dcp'
        if (directory / 'SUCCESS').stat().st_mtime < source.stat().st_mtime:
            raise SystemExit(f'Stale implementation: {directory}')
    return result


def number(value):
    try:
        return float(value)
    except (ValueError, TypeError):
        return None


def fmt(value):
    return 'N/A' if value is None else f'{value:.6f}'


rtl = read_rows(out / f'rtl_benchmark_{args.part}.csv')
if [row['id'] for row in rtl] != [f'S{i:02}' for i in range(1, 13)]:
    raise SystemExit('Incomplete or unexpected RTL benchmark campaign')
serial = next(row for row in rtl if row['id'] == 'S04')
merged = []
for row in rtl:
    synth = physical('synthesis', row)
    impl = physical('implementation', row)
    for key in ('m', 'n', 'p', 'data_width', 'dsp_requested', 'parallelism',
                'num_banks', 'a_mem_style', 'b_mem_style', 'c_mem_style',
                'clock_period_ns', 'vivado_version'):
        if synth[key] != impl[key]:
            raise SystemExit(f'Mismatched {key}: {row["id"]}')
    for key in ('ideal_cycles', 'mac_operations'):
        if int(row[key]) != int(synth[key]):
            raise SystemExit(f'Mismatched {key}: {row["id"]}')
    cycles = int(row['compute_cycles'])
    ideal = int(row['ideal_cycles'])
    macs = int(row['mac_operations'])
    dsp = int(synth['dsp_requested'])
    frequency = number(impl['target_freq_mhz'])
    fmax = number(impl['estimated_fmax_mhz'])
    same_size = macs == int(serial['mac_operations']) and all(synth[k] == '16' for k in ('m','n','p'))
    result = dict(row)
    result.update(conflict_extra_cycles=cycles-ideal,
                  conflict_penalty_pct=fmt(100*(cycles-ideal)/ideal),
                  mac_efficiency_pct=fmt(100*macs/(cycles*dsp)),
                  total_active_cycles=cycles+int(row['load_cycles'])+int(row['read_cycles'])+1,
                  speedup_cycles_vs_s04=fmt(int(serial['compute_cycles'])/cycles if same_size else None),
                  compute_us_at_target=fmt(cycles/frequency if frequency and impl['timing_status']=='MET' else None),
                  compute_us_at_estimated_fmax=fmt(cycles/fmax if fmax and fmax>0 else None))
    result.update({f'synth_{k}':v for k,v in synth.items() if k not in ('configuration','fpga_part')})
    result.update({f'impl_{k}':v for k,v in impl.items() if k not in ('configuration','fpga_part')})
    merged.append(result)

path = out / f'benchmark_results_{args.part}.csv'
fields = list(dict.fromkeys(key for row in merged for key in row))
with path.open('w', newline='') as handle:
    writer = csv.DictWriter(handle, fieldnames=fields)
    writer.writeheader()
    writer.writerows(merged)
print(f'[PASS] {len(merged)} configurations consolidated: {path}')
