
################################################################################
# Project     : easy_TPU
# File        : timing.xdc
# Author      : Bruno Spies
# Created     : 2026-12-12
#
# Description :
#   Defines the primary clock and timing constraints for the
#   parameterizable matrix multiplication accelerator.
#
#   Board-independent constraints intended for synthesis,
#   implementation and architectural performance evaluation.
#
# Target      : Xilinx Artix-7
# Tools       : Vivado 2025.2 / Target compatibility with 2019.1
################################################################################

################################################################################
# Primary clock
#
# Frequency  : 100 MHz
# Period     : 10 ns
# Duty cycle : 50%
################################################################################

create_clock \
    -name sys_clk \
    -period 10.000 \
    -waveform {0.000 5.000} \
    [get_ports clk_i]

################################################################################
# External interface timing
#
# Input and output delays are intentionally left unspecified.
# They depend on the external host and board-level timing.
################################################################################

################################################################################
# Physical constraints
#
# Pin assignments and I/O standards are intentionally omitted.
# They must be defined for the selected FPGA board before deployment.
################################################################################
