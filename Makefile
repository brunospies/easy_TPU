

# ------------------------------------------------------------------------------
# Project     : easy_TPU
# File        : Makefile
# Author      : Bruno Spies
# Created     : 2026-12-12
#
# Description :
#   Build and simulation automation for the easy_TPU project.
#   Provides VHDL analysis, elaboration, simulation, unit testing
#   and waveform visualization using GHDL and GTKWave.
# ------------------------------------------------------------------------------

# ==============================================================================
# Make configuration
# ==============================================================================

SHELL := /bin/bash
.SHELLFLAGS := -eu -o pipefail -c

.DEFAULT_GOAL := help

# ==============================================================================
# Project directories
# ==============================================================================

ROOT_DIR  := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
SRC_DIR   := $(ROOT_DIR)/src
TB_DIR    := $(ROOT_DIR)/tb
BUILD_DIR := $(ROOT_DIR)/build
GHDL_DIR  := $(BUILD_DIR)/ghdl

# ==============================================================================
# Tools
# ==============================================================================

GHDL    ?= ghdl
GTKWAVE ?= gtkwave

# ==============================================================================
# Simulation configuration
# ==============================================================================

VHDL_STD  ?= 08
TB        ?= tb_tpu_mac
STOP_TIME ?= 100us
WAVE      ?= 1

GHDL_FLAGS ?= --std=$(VHDL_STD)
SIM_FLAGS  ?= --assert-level=failure

# ==============================================================================
# RTL sources
#
# Keep files in dependency order:
#   1. Packages
#   2. Arithmetic units
#   3. Memory units
#   4. Processing elements
#   5. Control units
#   6. Top-level entity
# ==============================================================================

PKG_SRC := $(SRC_DIR)/pkg/tpu_pkg.vhd

COMPUTE_SRC := \
    $(SRC_DIR)/compute/tpu_mac.vhd \
    $(SRC_DIR)/compute/tpu_pe.vhd \
    $(SRC_DIR)/compute/tpu_compute_array.vhd

MEMORY_SRC := \
    $(SRC_DIR)/memory/tpu_matrix_memory.vhd \
    $(SRC_DIR)/memory/tpu_memory_bank.vhd

CONTROL_SRC := $(SRC_DIR)/control/tpu_controller.vhd

TOP_SRC :=  $(SRC_DIR)/TPU_top.vhd

RTL_SRC := \
    $(PKG_SRC) \
    $(COMPUTE_SRC) \
    $(MEMORY_SRC) \
    $(CONTROL_SRC) \
    $(TOP_SRC)

# ==============================================================================
# Testbench registry
# ==============================================================================

TESTBENCHES := \
    tb_tpu_mac \
    tb_tpu_matrix_memory \
    tb_tpu_pe \
    tb_tpu_compute_array \
    tb_tpu_memory_bank \
    tb_tpu_controller \
	tb_TPU_top

tb_tpu_mac_SRC := $(TB_DIR)/vhdl/tb_tpu_mac.vhd
tb_tpu_mac_PASS := ALL TPU MAC TESTS PASSED

tb_tpu_matrix_memory_SRC := $(TB_DIR)/vhdl/tb_tpu_matrix_memory.vhd
tb_tpu_matrix_memory_PASS := ALL TPU MEMORY TESTS PASSED

tb_tpu_pe_SRC := $(TB_DIR)/vhdl/tb_tpu_pe.vhd
tb_tpu_pe_PASS := ALL TPU PE TESTS PASSED

tb_tpu_compute_array_SRC := $(TB_DIR)/vhdl/tb_tpu_compute_array.vhd
tb_tpu_compute_array_PASS := ALL TPU COMPUTE ARRAY TESTS PASSED

tb_tpu_memory_bank_SRC := $(TB_DIR)/vhdl/tb_tpu_memory_bank.vhd
tb_tpu_memory_bank_PASS := ALL TPU MEMORY BANK TESTS PASSED

tb_tpu_controller_SRC := $(TB_DIR)/vhdl/tb_tpu_controller.vhd
tb_tpu_controller_PASS := ALL TPU CONTROLLER TESTS PASSED

tb_TPU_top_SRC := $(TB_DIR)/vhdl/tb_TPU_top.vhd
tb_TPU_top_PASS := ALL TPU TOP TESTS PASSED

TB_SRC  = $($(TB)_SRC)
TB_PASS = $($(TB)_PASS)

################################################################################
# Vivado configuration
################################################################################

VIVADO ?= vivado

VIVADO_FLAGS ?= -notrace

FPGA_PART ?= xc7a100tcsg324-1

VIVADO_DIR := $(BUILD_DIR)/vivado
VIVADO_SCRIPT_DIR := $(ROOT_DIR)/scripts/vivado

VIVADO_PROJECT_NAME := easy_TPU
VIVADO_PROJECT_DIR := $(VIVADO_DIR)/$(VIVADO_PROJECT_NAME)

VIVADO_PROJECT_FILE := $(VIVADO_PROJECT_DIR)/$(VIVADO_PROJECT_NAME).xpr

VIVADO_LOG_DIR := $(VIVADO_DIR)/logs

################################################################################
# TPU architecture configuration
################################################################################

M ?= 4
N ?= 4
P ?= 4

DATA_WIDTH ?= 8

DSP_COUNT ?= 4
PARALLELISM ?= 2

NUM_BANKS ?= $(DSP_COUNT)

A_MEM_STYLE ?= auto
B_MEM_STYLE ?= auto
C_MEM_STYLE ?= auto

VIVADO_JOBS ?= 2

# ==============================================================================
# Simulation output files
# ==============================================================================

SIM_DIR   = $(GHDL_DIR)/$(TB)
WAVE_FILE = $(SIM_DIR)/$(TB).ghw
LOG_FILE  = $(SIM_DIR)/simulation.log

ifeq ($(WAVE),1)
    WAVE_FLAGS = --wave="$(WAVE_FILE)"
else
    WAVE_FLAGS =
endif

# ==============================================================================
# Targets
# ==============================================================================

.PHONY: help
.PHONY: check check-gtkwave validate
.PHONY: analyze elaborate sim
.PHONY: test test-mac test-memory test-pe test-array test-bank test-controller test-top
.PHONY: wave list
.PHONY: clean

# ==============================================================================
# Help
# ==============================================================================

help:
	@echo ""
	@echo "============================================================"
	@echo " easy_TPU - Build and Simulation System"
	@echo "============================================================"
	@echo ""
	@echo "Available targets:"
	@echo ""
	@echo "  make help            Show this help message"
	@echo "  make check           Check required tools"
	@echo "  make analyze         Analyze VHDL sources"
	@echo "  make elaborate       Elaborate selected testbench"
	@echo "  make sim             Run selected testbench"
	@echo "  make test            Run all registered testbenches"
	@echo "  make test-mac        Run MAC unit tests"
	@echo "  make test-memory     Run memory unit tests"
	@echo "  make test-pe         Run PE unit tests"
	@echo "  make test-array      Run compute array unit tests"
	@echo "  make test-bank       Run memory bank unit tests"
	@echo "  make test-controller Run controller integration tests"
	@echo "  make test-top        Run TPU end-to-end tests"
	@echo "  make wave            Simulate and open GTKWave"
	@echo "  make list            List available testbenches"
	@echo "  make clean           Remove simulation artifacts"
	@echo ""
	@echo "Vivado targets:"
	@echo "  make vivado-create    Create Vivado project"
	@echo "  make vivado-recreate  Overwrite existing Vivado project"
	@echo "  make vivado-gui       Open Vivado graphical interface"
	@echo "  make vivado-clean     Remove Vivado build files"
	@echo ""
	@echo "Vivado options:"
	@echo "  FPGA_PART=<part>      Select target FPGA"
	@echo "  VIVADO=<path>         Select Vivado executable"
	@echo ""
	@echo "  make vivado-synth     Run Vivado synthesis"
	@echo ""
	@echo "Architecture options:"
	@echo "  M=<integer>           Matrix A rows"
	@echo "  N=<integer>           Inner matrix dimension"
	@echo "  P=<integer>           Matrix B columns"
	@echo "  DATA_WIDTH=<integer>  Operand width"
	@echo "  DSP_COUNT=<integer>   Number of MAC units"
	@echo "  PARALLELISM=<integer> Number of PEs"
	@echo "  NUM_BANKS=<integer>   Input memory banks"
	@echo "  A_MEM_STYLE=<style>   Matrix A memory style"
	@echo "  B_MEM_STYLE=<style>   Matrix B memory style"
	@echo "  C_MEM_STYLE=<style>   Matrix C memory style"
	@echo "  VIVADO_JOBS=<integer> Number of parallel jobs"
	@echo ""
	@echo "  make vivado-impl              Run Vivado implementation from checkpoint"
	@echo "  make vivado-impl-sweep        Run sequential implementations"
	@echo "  make vivado-impl-sweep-force  Repeat all implementations"
	@echo ""
	@echo "Benchmark targets:"
	@echo "  make benchmark          Run RTL latency benchmarks"
	@echo "  make benchmark-collect  Consolidate all experimental results"
	@echo ""
	@echo "  make vivado-archive        Create project archive"
	@echo "  make vivado-archive-force  Overwrite project archive"
	@echo "  make benchmark-plot     Generate benchmark figures"
	@echo ""
	@echo "Configuration variables:"
	@echo ""
	@echo "  TB=$(TB)"
	@echo "  VHDL_STD=$(VHDL_STD)"
	@echo "  STOP_TIME=$(STOP_TIME)"
	@echo "  WAVE=$(WAVE)"
	@echo ""
	@echo "Example:"
	@echo "  make sim TB=tb_tpu_mac"
	@echo "============================================================"

# ==============================================================================
# Dependency checks
# ==============================================================================

check:
	@echo "[CHECK] Checking GHDL..."
	@command -v "$(GHDL)" >/dev/null 2>&1 || { \
	    echo "[ERROR] GHDL not found."; \
	    exit 1; \
	}
	@"$(GHDL)" --version
	@echo "[OK] GHDL is available."

check-gtkwave:
	@echo "[CHECK] Checking GTKWave..."
	@command -v "$(GTKWAVE)" >/dev/null 2>&1 || { \
	    echo "[ERROR] GTKWave not found."; \
	    exit 1; \
	}
	@echo "[OK] GTKWave is available."

# ==============================================================================
# Configuration validation
# ==============================================================================

validate:
	@if [ -z "$(filter $(TB),$(TESTBENCHES))" ]; then \
	    echo "[ERROR] Unknown testbench: $(TB)"; \
	    echo "[INFO] Run 'make list' for available testbenches."; \
	    exit 1; \
	fi
	@if [ "$(WAVE)" != "0" ] && [ "$(WAVE)" != "1" ]; then \
	    echo "[ERROR] WAVE must be 0 or 1."; \
	    exit 1; \
	fi
	@for file in $(RTL_SRC) $(TB_SRC); do \
	    if [ ! -f "$$file" ]; then \
	        echo "[ERROR] Source file not found: $$file"; \
	        exit 1; \
	    fi; \
	done

# ==============================================================================
# VHDL analysis
# ==============================================================================

analyze: check validate
	@echo ""
	@echo "[BUILD] Analyzing VHDL sources..."
	@mkdir -p "$(SIM_DIR)"
	@cd "$(SIM_DIR)" && \
	    "$(GHDL)" -a $(GHDL_FLAGS) $(RTL_SRC) $(TB_SRC)
	@echo "[OK] Analysis completed."

# ==============================================================================
# Testbench elaboration
# ==============================================================================

elaborate: analyze
	@echo ""
	@echo "[BUILD] Elaborating $(TB)..."
	@cd "$(SIM_DIR)" && \
	    "$(GHDL)" -e $(GHDL_FLAGS) "$(TB)"
	@echo "[OK] Elaboration completed."

# ==============================================================================
# Simulation
# ==============================================================================

sim: elaborate
	@echo ""
	@echo "[SIM] Running $(TB)..."
	@echo "[SIM] Stop time: $(STOP_TIME)"
	@echo ""
	@cd "$(SIM_DIR)" && \
	    "$(GHDL)" -r $(GHDL_FLAGS) "$(TB)" \
	        $(SIM_FLAGS) \
	        --stop-time=$(STOP_TIME) \
	        $(WAVE_FLAGS) \
	        2>&1 | tee "$(LOG_FILE)"
	@grep -Fq -- "$(TB_PASS)" "$(LOG_FILE)" || { \
	    echo "[ERROR] Testbench did not complete successfully."; \
	    echo "[ERROR] Check $(LOG_FILE)"; \
	    exit 1; \
	}
	@echo ""
	@echo "[OK] Simulation completed successfully."
	@echo "[INFO] Log: $(LOG_FILE)"

# ==============================================================================
# Unit tests
# ==============================================================================

test:
	@echo ""
	@echo "[TEST] Running all registered testbenches..."
	@for tb in $(TESTBENCHES); do \
	    echo ""; \
	    echo "[TEST] Running $$tb"; \
	    $(MAKE) --no-print-directory sim TB="$$tb"; \
	done
	@echo ""
	@echo "============================================================"
	@echo " ALL TESTBENCHES PASSED"
	@echo "============================================================"

test-mac:
	@$(MAKE) --no-print-directory sim TB=tb_tpu_mac

test-memory:
	@$(MAKE) --no-print-directory sim TB=tb_tpu_matrix_memory

test-pe:
	@$(MAKE) --no-print-directory sim TB=tb_tpu_pe

test-array:
	@$(MAKE) --no-print-directory sim TB=tb_tpu_compute_array

test-bank:
	@$(MAKE) --no-print-directory sim TB=tb_tpu_memory_bank

test-controller:
	@$(MAKE) --no-print-directory sim TB=tb_tpu_controller

test-top:
	@$(MAKE) --no-print-directory sim TB=tb_TPU_top

# ==============================================================================
# Waveform visualization
# ==============================================================================

wave: check-gtkwave
	@$(MAKE) --no-print-directory sim TB="$(TB)" WAVE=1
	@echo "[WAVE] Opening GTKWave..."
	@"$(GTKWAVE)" "$(WAVE_FILE)"

# ==============================================================================
# List available testbenches
# ==============================================================================

list:
	@echo ""
	@echo "Available testbenches:"
	@for tb in $(TESTBENCHES); do \
	    echo "  - $$tb"; \
	done
	@echo ""

################################################################################
# Vivado project management
################################################################################

.PHONY: check-vivado
.PHONY: vivado-create
.PHONY: vivado-recreate
.PHONY: vivado-gui
.PHONY: vivado-clean

check-vivado:
	@command -v "$(VIVADO)" >/dev/null 2>&1 || { \
		echo "[ERROR] Vivado executable not found: $(VIVADO)"; \
		exit 1; \
	}

vivado-create: check-vivado
	@mkdir -p "$(VIVADO_LOG_DIR)"
	@echo "[BUILD] Creating Vivado project..."
	@$(VIVADO) -mode batch $(VIVADO_FLAGS) \
		-log "$(VIVADO_LOG_DIR)/create_project.log" \
		-journal "$(VIVADO_LOG_DIR)/create_project.jou" \
		-source "$(VIVADO_SCRIPT_DIR)/create_project.tcl" \
		-tclargs --part "$(FPGA_PART)"

vivado-recreate: check-vivado
	@mkdir -p "$(VIVADO_LOG_DIR)"
	@echo "[BUILD] Recreating Vivado project..."
	@$(VIVADO) -mode batch $(VIVADO_FLAGS) \
		-log "$(VIVADO_LOG_DIR)/create_project.log" \
		-journal "$(VIVADO_LOG_DIR)/create_project.jou" \
		-source "$(VIVADO_SCRIPT_DIR)/create_project.tcl" \
		-tclargs --part "$(FPGA_PART)" --force

vivado-gui: check-vivado
	@test -f "$(VIVADO_PROJECT_FILE)" || { \
		echo "[ERROR] Vivado project not found"; \
		echo "[INFO] Run make vivado-create first"; \
		exit 1; \
	}
	@$(VIVADO) -mode gui "$(VIVADO_PROJECT_FILE)"

vivado-clean:
	@echo "[CLEAN] Removing Vivado build files..."
	@rm -rf "$(VIVADO_DIR)"

################################################################################
# Vivado synthesis
################################################################################

.PHONY: vivado-synth

vivado-synth: check-vivado
	@test -f "$(VIVADO_PROJECT_FILE)" || { \
		echo "[ERROR] Vivado project not found"; \
		echo "[INFO] Run make vivado-create first"; \
		exit 1; \
	}
	@mkdir -p "$(VIVADO_LOG_DIR)"
	@echo "[BUILD] Running Vivado synthesis..."
	@"$(VIVADO)" -mode batch $(VIVADO_FLAGS) \
		-log "$(VIVADO_LOG_DIR)/synthesize.log" \
		-journal "$(VIVADO_LOG_DIR)/synthesize.jou" \
		-source "$(VIVADO_SCRIPT_DIR)/synthesize.tcl" \
		-tclargs \
			--m "$(M)" \
			--n "$(N)" \
			--p "$(P)" \
			--data-width "$(DATA_WIDTH)" \
			--dsp-count "$(DSP_COUNT)" \
			--parallelism "$(PARALLELISM)" \
			--num-banks "$(NUM_BANKS)" \
			--a-mem-style "$(A_MEM_STYLE)" \
			--b-mem-style "$(B_MEM_STYLE)" \
			--c-mem-style "$(C_MEM_STYLE)" \
			--jobs "$(VIVADO_JOBS)"

################################################################################
# Vivado sweep
################################################################################

.PHONY: vivado-sweep

vivado-sweep: check-vivado
	@FPGA_PART="$(FPGA_PART)" \
		VIVADO="$(VIVADO)" \
		VIVADO_JOBS="$(VIVADO_JOBS)" \
		bash "$(VIVADO_SCRIPT_DIR)/run_syntheses.sh"

################################################################################
# Vivado implementation
################################################################################

.PHONY: vivado-impl

vivado-impl: check-vivado
	@mkdir -p "$(VIVADO_LOG_DIR)"
	@echo "[BUILD] Running Vivado implementation..."
	@"$(VIVADO)" -mode batch $(VIVADO_FLAGS) \
		-log "$(VIVADO_LOG_DIR)/implement.log" \
		-journal "$(VIVADO_LOG_DIR)/implement.jou" \
		-source "$(VIVADO_SCRIPT_DIR)/implement.tcl" \
		-tclargs \
			--part "$(FPGA_PART)" \
			--m "$(M)" \
			--n "$(N)" \
			--p "$(P)" \
			--data-width "$(DATA_WIDTH)" \
			--dsp-count "$(DSP_COUNT)" \
			--parallelism "$(PARALLELISM)" \
			--num-banks "$(NUM_BANKS)" \
			--a-mem-style "$(A_MEM_STYLE)" \
			--b-mem-style "$(B_MEM_STYLE)" \
			--c-mem-style "$(C_MEM_STYLE)" \
			--jobs "$(VIVADO_JOBS)"
################################################################################
# Vivado implementation experiments
################################################################################

.PHONY: vivado-impl-sweep
.PHONY: vivado-impl-sweep-force

vivado-impl-sweep: check-vivado
	@FPGA_PART="$(FPGA_PART)" \
		VIVADO="$(VIVADO)" \
		VIVADO_JOBS="$(VIVADO_JOBS)" \
		bash "$(VIVADO_SCRIPT_DIR)/run_implementations.sh"

vivado-impl-sweep-force: check-vivado
	@FPGA_PART="$(FPGA_PART)" \
		VIVADO="$(VIVADO)" \
		VIVADO_JOBS="$(VIVADO_JOBS)" \
		bash "$(VIVADO_SCRIPT_DIR)/run_implementations.sh" --force

################################################################################
# Vivado project archive
################################################################################

.PHONY: vivado-archive
.PHONY: vivado-archive-force

vivado-archive: check-vivado
	@mkdir -p "$(VIVADO_LOG_DIR)"
	@echo "[BUILD] Creating Vivado project archive..."
	@"$(VIVADO)" -mode batch $(VIVADO_FLAGS) \
		-log "$(VIVADO_LOG_DIR)/archive.log" \
		-journal "$(VIVADO_LOG_DIR)/archive.jou" \
		-source "$(VIVADO_SCRIPT_DIR)/archive_project.tcl"

vivado-archive-force: check-vivado
	@mkdir -p "$(VIVADO_LOG_DIR)"
	@echo "[BUILD] Recreating Vivado project archive..."
	@"$(VIVADO)" -mode batch $(VIVADO_FLAGS) \
		-log "$(VIVADO_LOG_DIR)/archive.log" \
		-journal "$(VIVADO_LOG_DIR)/archive.jou" \
		-source "$(VIVADO_SCRIPT_DIR)/archive_project.tcl" \
		-tclargs --force

################################################################################
# Architecture benchmarks
################################################################################

.PHONY: benchmark
.PHONY: benchmark-collect

benchmark:
	@GHDL="$(GHDL)" \
		FPGA_PART="$(FPGA_PART)" \
		bash "$(ROOT_DIR)/scripts/benchmark/run_benchmark.sh"

benchmark-collect:
	@python3 "$(ROOT_DIR)/scripts/benchmark/collect_results.py" \
		--part "$(FPGA_PART)"

################################################################################
# Benchmark visualization
################################################################################

.PHONY: benchmark-plot

benchmark-plot:
	@python3 "$(ROOT_DIR)/scripts/benchmark/plot_results.py" \
		--part "$(FPGA_PART)"

# ==============================================================================
# Cleanup
# ==============================================================================

clean:
	@echo "[CLEAN] Removing simulation artifacts..."
	@rm -rf -- "$(GHDL_DIR)"
	@echo "[OK] Cleanup completed."
