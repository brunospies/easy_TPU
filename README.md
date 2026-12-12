# easy_TPU

**A configurable FPGA matrix multiplication accelerator written in VHDL-2008.**

Developed by **Bruno Spies** as an academic embedded AI / FPGA architecture project at ENSEIRB-MATMECA. The design explores the trade-offs between arithmetic parallelism, memory banking, FPGA resource utilization and execution latency.

The accelerator computes signed integer matrix products `C = A × B` using configurable multiply-accumulate (MAC) units, processing elements (PEs), banked operand memories and an autonomous controller. The project includes self-checking RTL simulations, automated Vivado synthesis and implementation, reproducible benchmarks and experimental reports.

![VHDL-2008](https://img.shields.io/badge/VHDL-2008-blue) ![FPGA](https://img.shields.io/badge/FPGA-Artix--7-green) ![License](https://img.shields.io/badge/License-Apache%202.0-blue)

## Table of contents

- [Features](#features)
- [Architecture](#architecture)
- [Configuration](#configuration)
- [Host interface](#host-interface)
- [Repository structure](#repository-structure)
- [Requirements](#requirements)
- [Quick start](#quick-start)
- [Vivado workflow](#vivado-workflow)
- [Benchmark workflow](#benchmark-workflow)
- [Experimental results](#experimental-results)
- [Performance model](#performance-model)
- [Project delivery and compatibility](#project-delivery-and-compatibility)
- [Limitations and future work](#limitations-and-future-work)
- [License](#license)

## Features

- Independently configurable matrix dimensions `M`, `N` and `P`.
- Signed integer operands, with 8-bit inputs by default and a derived accumulator width.
- Configurable number of MACs and PEs, with DSP48E1 inference on Artix-7.
- Independently configurable memory styles for A, B and C: automatic, block RAM, distributed RAM or registers.
- Banked operand memories with conflict-aware scheduling and operand broadcast.
- Row-major host interface and automatic internal transposition of B.
- Simultaneous loading of both input matrices, autonomous execution and cycle counter.
- Self-checking VHDL testbenches and parameterized latency benchmarks.
- Sequential synthesis and implementation campaigns, checkpoint reuse, CSV consolidation and publication-ready figures.

## Architecture

For A of size M × N and B of size N × P, the accelerator produces C of size M × P:

$$ C_{i,j}=\sum_{k=0}^{N-1} A_{i,k}B_{k,j} $$

```mermaid
flowchart TD
    H[External host] -->|Row-major writes| A[Banked memory A]
    H -->|Row-major writes| T[B address transposition]
    T --> B[Banked memory B]
    H -->|start / reset| CTRL[Controller and greedy scheduler]
    CTRL -->|Read requests| A
    CTRL -->|Read requests| B
    A -->|Read data| CTRL
    B -->|Read data| CTRL
    CTRL -->|Operands and enables| CA[Compute array]
    CA -->|PE results| CTRL
    CTRL -->|Result writes| C[Matrix memory C]
    C -->|Synchronous readback| H
    CTRL -->|busy / done / cycle count| H
```

### RTL modules

| Module | Responsibility |
|---|---|
| `tpu_pkg` | Default parameters and integer sizing functions |
| `tpu_mac` | Signed multiply-accumulate with enable, clear and synchronous reset |
| `tpu_pe` | Group of MACs and combinational reduction of partial accumulators |
| `tpu_compute_array` | Parallel PEs, per-PE controls and per-lane enables |
| `tpu_matrix_memory` | Synchronous-read memory with configurable inference style |
| `tpu_memory_bank` | Interleaved banks, one logical write and independent bank reads |
| `tpu_controller` | Scheduling, operand routing, accumulation and result storage |
| `TPU_top` | Host interface, B address remapping and integration of all modules |

### Compute organization

`DSP_COUNT` specifies the number of logical MAC units. `PARALLELISM` specifies the number of PEs. Each PE contains `DSP_COUNT / PARALLELISM` MACs. For example, 10 MACs and two PEs form two groups of five MACs. Each PE accumulates one output element at a time; partial final groups are handled by lane enables.

The controller processes batches of up to `PARALLELISM` output elements. Within each batch it clears the PEs, issues synchronous memory reads, accumulates products, and stores the results. A greedy scheduler selects compatible pending lanes in ascending order. Multiple lanes can share the same operand read, but distinct addresses in the same bank must be serviced in separate rounds.

### Memory organization

| Matrix | Logical depth | Element width | Internal address |
|---|---:|---|---|
| A | M × N | DATA_WIDTH | `i*N + k` |
| B | N × P | DATA_WIDTH | `j*N + k` |
| C | M × P | ACC_WIDTH | `i*P + j` |

The external B address is `k*P + j`; `TPU_top` translates it internally. A and B use `NUM_BANKS` interleaved banks each. For internal logical address `a`, the bank is `a mod NUM_BANKS` and the local address is `a / NUM_BANKS` (integer division). Bank depth is the ceiling of logical depth divided by bank count. C uses a single logical memory. All memory reads are synchronous; read outputs retain their value when disabled. Memory contents are not reset.

## Configuration

| Generic | Default | Description |
|---|---|---|
| `M` | 4 | Rows of A and C |
| `N` | 4 | Shared inner dimension |
| `P` | 4 | Columns of B and C |
| `DATA_WIDTH` | 8 | Signed input width |
| `ACC_WIDTH` | 2 × DATA_WIDTH + ceil(log2(N)) | Signed accumulator and result width |
| `DSP_COUNT` | 4 | Logical MAC count |
| `PARALLELISM` | 2 | Number of PEs |
| `NUM_BANKS` | DSP_COUNT | Number of banks per input matrix |
| `A_MEM_STYLE` | `auto` | A storage inference style |
| `B_MEM_STYLE` | `auto` | B storage inference style |
| `C_MEM_STYLE` | `auto` | C storage inference style |

All integer parameters must be positive; `DSP_COUNT >= PARALLELISM` and `DSP_COUNT mod PARALLELISM = 0`. The accumulator must be at least as wide as the derived default. Physical DSP inference and feasible configuration sizes depend on the target device and synthesis. Generics are elaboration-time parameters, not runtime registers.

## Host interface

All signals are synchronous to the rising edge of `clk_i`. Control signals are active high.

| Port(s) | Direction | Purpose |
|---|---|---|
| `clk_i`, `rst_i` | In | Clock and synchronous reset |
| `start_i` | In | Rising-edge execution request |
| `busy_o`, `done_o` | Out | Execution active and one-cycle completion pulse |
| `cycle_count_o` | Out | Unsigned 32-bit compute cycle count |
| `a_wr_en_i`, `a_wr_addr_i`, `a_wr_data_i` | In | Load matrix A in row-major order |
| `b_wr_en_i`, `b_wr_addr_i`, `b_wr_data_i` | In | Load matrix B in row-major order |
| `c_rd_en_i`, `c_rd_addr_i` | In | Synchronous result read request |
| `c_rd_data_o` | Out | Signed result encoded as a logic vector |

Address widths are `max(1, ceil(log2(depth)))`; A/B data ports are `DATA_WIDTH` bits and C is `ACC_WIDTH` bits. Only valid logical addresses may be accessed.

### Execution protocol

1. Assert reset for at least one rising edge, then deassert it.
2. While idle, write all A and B elements using their respective write interfaces. Both matrices can be loaded simultaneously.
3. Pulse `start_i` for one cycle after loading. Wait for `done_o`.
4. Read C using row-major addresses; sample each result after the rising edge that accepts its read request.
5. Wait until `done_o` returns low before issuing a new start edge.

Host writes and reads are blocked during busy and reset. Start requests while busy are ignored; holding start high does not trigger repeated executions. Reset aborts execution but preserves memory contents, so C may contain stale or partial results until a new computation completes. There is no automatic check that all operands have been loaded. The cycle counter excludes loading, readback and the start acceptance edge.

## Repository structure

```text
easy_TPU/
├── src/
│   ├── pkg/tpu_pkg.vhd
│   ├── compute/                   # MAC, PE, compute array
│   ├── memory/                    # Matrix memory and banks
│   ├── control/tpu_controller.vhd
│   └── TPU_top.vhd
├── tb/vhdl/                       # Unit, integration, E2E and benchmark tests
├── constraints/timing.xdc
├── scripts/
│   ├── vivado/
│   │   ├── create_project.tcl
│   │   ├── synthesize.tcl
│   │   ├── run_syntheses.sh
│   │   ├── implement.tcl
│   │   ├── run_implementations.sh
│   │   └── archive_project.tcl
│   └── benchmark/
│       ├── run_benchmark.sh
│       ├── collect_results.py
│       └── plot_results.py
├── reports/                       # Experimental outputs
├── build/                         # Generated projects and simulation files
├── delivery/                      # Generated project archive
├── Makefile
├── README.md
└── LICENSE
```

`build/` and `delivery/` are generated locally. Preserve the source tree, scripts, constraints and relevant CSV/RPT files in version control. Large checkpoints and temporary logs need not be committed.

## Requirements

| Tool | Purpose |
|---|---|
| GNU Make, Bash, coreutils, `flock` (util-linux) | Automation on Linux |
| GHDL with VHDL-2008 support (e.g. mcode backend) | RTL simulation |
| GTKWave (optional) | Waveform inspection |
| AMD Vivado 2025.2 with Artix-7 device support | Validated experimental toolchain |
| Python 3 and Matplotlib | CSV consolidation and plotting (Matplotlib only for plotting) |
| Git (optional) | Version control and archive revision metadata |

Example Debian/Ubuntu installation (Vivado must be installed separately):

```bash
sudo apt install make ghdl ghdl-mcode gtkwave python3 python3-matplotlib util-linux git
```

Load the Vivado installation environment (`settings64.sh`) if necessary, then verify:

```bash
ghdl --version
vivado -version
python3 -c 'import matplotlib; print(matplotlib.__version__)'
```

The default target is `xc7a100tcsg324-1` (Artix-7). The XDC defines a 10 ns primary clock on `clk_i`; it does not specify board pins or I/O standards.

## Quick start

From the repository root:

```bash
make help
make test WAVE=0
make vivado-create
make vivado-synth
make vivado-impl
```

### RTL verification

| Testbench | Coverage |
|---|---|
| `tb_tpu_mac` | Signed MAC arithmetic, enable, clear, reset |
| `tb_tpu_matrix_memory` | Synchronous reads, writes and memory styles |
| `tb_tpu_pe` | Lane masking, partial sums and accumulation |
| `tb_tpu_compute_array` | Multiple PE/MAC configurations |
| `tb_tpu_memory_bank` | Bank addressing, concurrent reads and retention |
| `tb_tpu_controller` | Scheduling, integration and execution protocol |
| `tb_TPU_top` | End-to-end matrix multiplication and host protection |
| `tb_tpu_benchmark` | Parameterized mathematical checks and latency measurement |

The first seven tests are included in the standard regression. The benchmark test is invoked separately. Examples:

```bash
make test-top
make sim TB=tb_tpu_mac WAVE=0
make wave TB=tb_TPU_top
```

The functional regression was validated with GHDL during development. Cocotb is not required by this workflow.

## Vivado workflow

Create a project, optionally specifying the target part:

```bash
make vivado-create FPGA_PART=xc7a100tcsg324-1
make vivado-gui
```

The project is generated at `build/vivado/easy_TPU/easy_TPU.xpr`. The creation script adds RTL, seven simulation testbenches and XDC files. If a new source or constraint file is added, use `make vivado-recreate` (this replaces the generated project; preserve required results first).

Run a custom configuration:

```bash
make vivado-synth M=16 N=16 P=16 DATA_WIDTH=8 \
    DSP_COUNT=10 PARALLELISM=2 NUM_BANKS=4
make vivado-impl M=16 N=16 P=16 DATA_WIDTH=8 \
    DSP_COUNT=10 PARALLELISM=2 NUM_BANKS=4
```

Use identical generics and FPGA part for both stages. `vivado-synth` uses the part of the existing project; recreate it first when changing devices. `vivado-impl` opens the matching synthesis checkpoint and does not repeat synthesis. It runs logical optimization, placement, physical optimization and routing. A timing violation is recorded as an experimental result rather than treated as a routing failure.

Useful variables: `VIVADO`, `FPGA_PART`, `VIVADO_JOBS` (default 2), `VIVADO_FLAGS` (e.g. `-notrace`) and all architecture parameters. To compare memory styles, set all three `*_MEM_STYLE` variables to `block`, `distributed`, `registers` or `auto`.

### Sequential campaigns

```bash
make vivado-sweep
make vivado-impl-sweep
```

If the optional Makefile shortcuts are not installed, use:

```bash
bash scripts/vivado/run_syntheses.sh
bash scripts/vivado/run_implementations.sh
```

The campaigns run one configuration at a time, stop on a failed execution and skip completed results. The implementation campaign requires all synthesis checkpoints. The `--force` argument repeats the corresponding campaign; use it after changing RTL, constraints or tool versions. The shared lock protects against simultaneous campaigns, not manual Vivado invocations. Do not modify the generated project while a campaign is running.

Results are stored under `reports/synthesis/<part>/<config_id>/` and `reports/implementation/<part>/<config_id>/`. Each successful configuration has a `SUCCESS` marker, `summary.csv`, utilization and timing reports, and a synthesis or routed checkpoint. Repeating the same configuration overwrites its output; clock period and Vivado version are not encoded in the directory identifier.

## Benchmark workflow

```bash
make benchmark
make benchmark-collect
make benchmark-plot
```

Equivalent direct commands:

```bash
bash scripts/benchmark/run_benchmark.sh
python3 scripts/benchmark/collect_results.py --part xc7a100tcsg324-1
python3 scripts/benchmark/plot_results.py --part xc7a100tcsg324-1
```

The RTL benchmark compiles into `build/benchmark/ghdl/` and runs the twelve configurations with two deterministic matrix products each. It checks all output elements against an independent integer reference model and verifies the cycle counter. No waveform is required.

The collector combines RTL, synthesis and implementation CSV files by configuration. The plotting script reads the consolidated CSV and produces 16 figures in PNG (300 DPI), SVG and PDF.

| Output | Location |
|---|---|
| RTL measurements | `reports/benchmark/rtl_benchmark_xc7a100tcsg324-1.csv` |
| Consolidated results | [`reports/benchmark/benchmark_results_xc7a100tcsg324-1.csv`](reports/benchmark/benchmark_results_xc7a100tcsg324-1.csv) |
| Figures | [`reports/figures/xc7a100tcsg324-1/`](reports/figures/xc7a100tcsg324-1/) |

Run collection after both physical campaigns and RTL benchmarking have completed. Existing synthesis/implementation checkpoints must be available for checkpoint freshness checks. Plotting only needs the consolidated CSV and does not invoke Vivado.

## Experimental results

The December 2026 campaign used Vivado 2025.2, Artix-7 `xc7a100tcsg324-1`, signed INT8 operands and a 100 MHz target clock. All 12 configurations were synthesized, routed and benchmarked in RTL simulation. The requested DSP count matched the inferred DSP count in all configurations. Eleven configurations met internal setup and hold requirements at 100 MHz; S06 did not meet setup timing.

| ID | M×N×P | DSPs | PEs | Banks | Memory | Cycles | LUTs | FFs | BRAM36 eq. | Est. Fmax (MHz) | Timing |
|---|---|---:|---:|---:|---|---:|---:|---:|---:|---:|---|
| S01 | 4×4×4 | 4 | 2 | 4 | auto | 88 | 305 | 140 | 0.0 | 124.78 | MET |
| S02 | 8×8×8 | 4 | 2 | 4 | auto | 608 | 316 | 127 | 0.5 | 128.49 | MET |
| S03 | 16×16×16 | 4 | 2 | 4 | auto | 4480 | 384 | 132 | 0.5 | 123.64 | MET |
| S04 | 16×16×16 | 1 | 1 | 4 | auto | 8704 | 276 | 124 | 0.5 | 128.22 | MET |
| S05 | 16×16×16 | 8 | 2 | 4 | auto | 2432 | 458 | 138 | 0.5 | 121.61 | MET |
| S06 | 16×16×16 | 10 | 2 | 4 | auto | 3968 | 1517 | 195 | 0.5 | 25.16 | VIOLATED |
| S07 | 16×16×16 | 4 | 1 | 4 | auto | 2560 | 354 | 128 | 0.5 | 119.76 | MET |
| S08 | 16×16×16 | 4 | 4 | 4 | auto | 8512 | 407 | 136 | 0.5 | 118.36 | MET |
| S09 | 16×16×16 | 4 | 2 | 8 | auto | 4480 | 514 | 200 | 0.5 | 123.06 | MET |
| S10 | 16×16×16 | 4 | 2 | 4 | block | 4480 | 293 | 68 | 4.5 | 109.59 | MET |
| S11 | 16×16×16 | 4 | 2 | 4 | distributed | 4480 | 517 | 152 | 0.0 | 130.69 | MET |
| S12 | 16×16×16 | 4 | 2 | 4 | registers | 4480 | 3414 | 9374 | 0.0 | 120.15 | MET |

Resource counts are post-implementation. Cycles are measured in RTL simulation; Fmax is estimated from internal post-route setup slack, not experimentally measured on a physical board.

### Scaling and parallelism

![Scalability of measured latency](reports/figures/xc7a100tcsg324-1/01_scalability_cycles.png)

S01–S03 increase the square matrix dimension from 4 to 16 while holding arithmetic resources constant. The workload grows by 64×, while routed LUT utilization increases from 305 to 384.

![Impact of PE parallelism](reports/figures/xc7a100tcsg324-1/04_parallelism_cycles.png)

S05 (eight MACs) achieves 2,432 cycles or 24.32 µs at 100 MHz. S07 (four MACs, one PE) achieves 2,560 cycles or 25.60 µs, with half the DSPs and 354 rather than 458 LUTs. S07 is a particularly attractive resource/performance compromise among the evaluated configurations. S08, despite four PEs, achieves only 1.02× cycle speedup over the serial reference S04 due to banking conflicts.

### Memory architecture

![Memory styles and LUT usage](reports/figures/xc7a100tcsg324-1/09_memory_lut_total.png)

![Memory styles and flip-flop usage](reports/figures/xc7a100tcsg324-1/10_memory_flip_flops.png)

S03 and S10–S12 use the same dimensions, MACs, PEs and banks. All require 4,480 compute cycles. Forced BRAM storage reduces routed LUT usage by 91.4% and FF usage by 99.3% relative to register storage, at a cost of 4.5 BRAM36-equivalent blocks. S09 increases banking from four to eight without reducing latency: for N=16, the bank mapping still produces conflicts at equal inner indices.

### Timing

![Post-synthesis and post-route frequency estimates](reports/figures/xc7a100tcsg324-1/13_frequency_estimates.png)

S06 (ten MACs, two PEs) has internal post-route setup slack of −29.745 ns at 100 MHz, yielding an estimated internal Fmax of 25.16 MHz. Its critical path starts in the controller's `k_base_reg` logic and ends at the registered read output of a B memory bank. The combinational scheduler and operand address path are the primary optimization candidates; the experiment does not isolate a single root cause. S06 remains a valid routed and functionally simulated design, but must not be reported as meeting the 100 MHz target.

## Performance model

Define `D = DSP_COUNT`, `Q = PARALLELISM`, `L = D/Q`, and `G = ceil(MP/Q)`. With one clear per output batch, two cycles per read/accumulate round and one result write per output element, the ideal compute latency without bank conflicts is:

$$ C_{ideal}=G+2G\left\lceil\frac{N}{L}\right\rceil+MP $$

If `R` is the actual total number of scheduler rounds, the compute latency is `G + 2R + MP`. Conflict overhead is the difference between measured and ideal cycles. MAC efficiency is `100*M*N*P/(D*C_measured)`. The cycle speedup uses S04 as a serial reference only for identical matrix dimensions.

The active transaction cycle count includes `max(MN, NP)` operand write cycles, one start-acceptance cycle, measured compute cycles and `MP` result read cycles. Host idle time and communication overhead are excluded.

At a clock frequency in MHz, compute time in microseconds is `C_measured / frequency_MHz`. An approximate internal frequency limit is `1000/(clock_period_ns - setup_slack_ns)`. The latter estimate assumes the same timing path and implementation; it is not a frequency sweep or a guarantee of timing closure at that frequency. Times at 100 MHz are reported only when internal setup and hold timing are met.

## Project delivery and compatibility

Generate a Vivado project archive (after completing the campaigns):

```bash
make vivado-archive
```

The archive script restores default generics, selects the normal synthesis and simulation tops, exports a recreation Tcl script and excludes generated run results from the archive. It is intended to produce `delivery/easy_TPU_vivado_2025.2.zip`, a recreation Tcl file and a manifest. Use `make vivado-archive-force` to overwrite existing delivery files. Inspect the archive with `unzip -t` before submission.

**Version compatibility:** the experimental results were obtained with Vivado 2025.2. Vivado 2019.1 compatibility is intended but has not been tested. A newer `.xpr`, archive or DCP is not guaranteed to open in an older Vivado release. Deliver the source files, constraints, manually maintained `create_project.tcl` and experimental reports alongside the archive. To recreate from sources in the older release, try:

```bash
vivado -mode batch -source scripts/vivado/create_project.tcl \
    -tclargs --part xc7a100tcsg324-1
```

This recreates a project using the installed tool version; it is not a backwards conversion of a 2025.2 archive. Tool-specific adjustments may still be necessary.

## Limitations and future work

- No board-level deployment, pin assignments, I/O electrical standards or host interface timing constraints have been validated. No bitstream or physical board measurements are claimed.
- The current scheduler uses combinational greedy arbitration and non-overlapped read/accumulate phases. Its critical path and banking conflicts limit scalability.
- Memory contents persist across reset; software must initialize all operands before starting. There is no AXI interface or DMA engine.
- The campaign covers twelve selected configurations, not the entire parameter space. RTL checks do not replace post-route simulation or hardware testing.
- Future improvements include pipelined scheduling, precomputed addresses, conflict-reducing memory layouts, overlapped memory/compute stages, broader rectangular matrix benchmarks and clock-period sweeps.

## License

Distributed under the [Apache License 2.0](LICENSE).

**Author:** Bruno Spies.
