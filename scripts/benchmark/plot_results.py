#!/usr/bin/env python3
################################################################################
# Project     : easy_TPU
# File        : plot_results.py
# Author      : Bruno Spies
# Created     : 2026-12-12
# Description : Generate publication-ready plots from consolidated benchmarks.
################################################################################
import argparse
import csv
import math
from pathlib import Path

import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
from matplotlib.ticker import MaxNLocator

ROOT = Path(__file__).resolve().parents[2]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--part', default='xc7a100tcsg324-1')
    parser.add_argument('--input', type=Path)
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    source = args.input or ROOT / 'reports' / 'benchmark' / f'benchmark_results_{args.part}.csv'
    output = args.output or ROOT / 'reports' / 'figures' / args.part
    with source.open(newline='', encoding='utf-8-sig') as handle:
        data = list(csv.DictReader(handle))
    rows = {r['id']: r for r in data}
    ids = [f'S{i:02d}' for i in range(1, 13)]
    if len(data) != 12 or set(rows) != set(ids):
        parser.error('Expected exactly one row for each of S01–S12')
    if any(r['fpga_part'] != args.part for r in data):
        parser.error('FPGA part mismatch')
    def val(i, key):
        try:
            v = float(rows[i][key])
            if math.isfinite(v):
                return v
        except (ValueError, KeyError, TypeError):
            pass
        raise ValueError(f'{i}: missing or invalid {key}')
    def values(group, key):
        return [val(i, key) for i in group]
    targets = set(values(ids, 'impl_target_freq_mhz'))
    if len(targets) != 1:
        parser.error('Experiments must share a target frequency')
    target = targets.pop()
    output.mkdir(parents=True, exist_ok=True)
    plt.rcParams.update({'font.size': 10, 'axes.spines.top': False,
                         'axes.spines.right': False, 'pdf.fonttype': 42,
                         'svg.fonttype': 'none'})
    def figure(title, ylabel, labels):
        fig, ax = plt.subplots(figsize=(8.5, 4.5))
        ax.set(title=title, ylabel=ylabel, xticks=range(len(labels)), xticklabels=labels)
        ax.grid(axis='y', alpha=.25)
        ax.set_axisbelow(True)
        return fig, ax
    def save(fig, name):
        fig.tight_layout()
        for ext in ('png', 'svg', 'pdf'):
            fig.savefig(output / f'{name}.{ext}', dpi=300, bbox_inches='tight')
        plt.close(fig)
        print(f'[PASS] {name}')
    def bar(name, title, ylabel, group, key, labels=None, integer=False):
        fig, ax = figure(title, ylabel, labels or group)
        bars = ax.bar(range(len(group)), values(group, key))
        ax.bar_label(bars, fmt='%.0f' if integer else '%.2f', padding=3, fontsize=9)
        ax.set_ylim(bottom=0)
        ax.margins(y=.16)
        if integer:
            ax.yaxis.set_major_locator(MaxNLocator(integer=True))
        save(fig, name)
    def grouped(name, title, ylabel, group, keys, legends, labels=None, threshold=None):
        fig, ax = figure(title, ylabel, labels or group)
        width = .8 / len(keys)
        for j, (key, legend) in enumerate(zip(keys, legends)):
            ax.bar([i + (j-(len(keys)-1)/2)*width for i in range(len(group))],
                   values(group, key), width, label=legend)
        if threshold is not None:
            ax.axhline(threshold, linestyle='--', label=f'Target: {threshold:g}')
        ax.legend(frameon=False)
        save(fig, name)
    bar('01_scalability_cycles', 'Matrix-size scalability (4 MACs, 2 PEs)', 'Compute cycles', ids[:3], 'compute_cycles', ['4 × 4','8 × 8','16 × 16'], True)
    grouped('02_scalability_resources', 'Matrix-size scalability: routed resources', 'Resource count', ids[:3], ['impl_lut_total','impl_flip_flops'], ['LUTs','Flip-flops'], ['4 × 4','8 × 8','16 × 16'])
    group = ['S04','S03','S05','S06']
    grouped('03_dsp_inference', 'Requested MACs versus physical DSPs', 'Count', group, ['synth_dsp_requested','impl_dsp_used'], ['Requested MACs','Routed DSPs'], ['1','4','8','10'])
    group = ['S07','S03','S08']
    bar('04_parallelism_cycles', 'PE distribution (4 MACs, 4 banks)', 'Compute cycles', group, 'compute_cycles', ['1 PE','2 PEs','4 PEs'], True)
    bar('05_banking_cycles', 'Memory banking (4 MACs, 2 PEs)', 'Compute cycles', ['S03','S09'], 'compute_cycles', ['4 banks','8 banks'], True)
    group = ['S03','S04','S05','S06','S07','S08','S09']
    fig, ax = figure('Compute latency and bank-conflict overhead', 'Cycles', group)
    ideal = values(group, 'ideal_cycles')
    ax.bar(range(len(group)), ideal, label='Ideal cycles')
    ax.bar(range(len(group)), values(group,'conflict_extra_cycles'), bottom=ideal, label='Conflict overhead')
    ax.legend(frameon=False)
    save(fig,'06_conflict_overhead')
    bar('07_mac_efficiency','Nominal MAC utilization during computation','Efficiency (%)',group,'mac_efficiency_pct')
    bar('08_cycle_speedup','Cycle speedup relative to serial S04 (16 × 16)','Speedup (×)',ids[2:],'speedup_cycles_vs_s04')
    group = ['S03','S10','S11','S12']
    for number, key, ylabel in [('09','impl_lut_total','LUTs'),('10','impl_flip_flops','Flip-flops'),('11','impl_bram36_equivalent','36-Kbit BRAM equivalents'),('12','impl_lutram_luts','LUTRAM LUTs')]:
        bar(f'{number}_memory_{key[5:]}','Memory style comparison (16 × 16)',ylabel,group,key,['Auto','BRAM','LUTRAM','Registers'],key!='impl_bram36_equivalent')
    grouped('13_frequency_estimates','Internal frequency estimates before and after routing','Estimated frequency (MHz)',ids,['synth_estimated_fmax_mhz','impl_estimated_fmax_mhz'],['Post-synthesis','Post-route'],threshold=target)
    grouped('14_setup_slack','Internal setup slack at target frequency','Slack (ns)',ids,['synth_setup_slack_ns','impl_setup_slack_ns'],['Post-synthesis','Post-route'],threshold=0)
    group = ids[2:]
    fig, ax = figure(f'Compute time at {target:g} MHz (16 × 16)', 'Calculated time (µs)', group)
    for j,i in enumerate(group):
        if rows[i]['impl_timing_status'] == 'MET':
            ax.bar(j, val(i,'compute_us_at_target'))
        else:
            ax.text(j,.03,'Timing\nnot met',transform=ax.get_xaxis_transform(),ha='center',va='bottom',fontsize=8)
    save(fig,'15_compute_time_target')
    bar('16_compute_time_estimated','Compute time at estimated post-route Fmax (16 × 16)','Estimated time (µs)',group,'compute_us_at_estimated_fmax')
    print(f'[INFO] Figures saved to {output}')


if __name__ == '__main__':
    main()
