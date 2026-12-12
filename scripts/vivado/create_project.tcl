
################################################################################
# Project     : easy_TPU
# File        : create_project.tcl
# Author      : Bruno Spies
# Created     : 2026-12-12
#
# Description :
#   Creates and configures the Vivado project for easy_TPU.
#   Registers RTL sources, VHDL testbenches and XDC constraints.
#   Supports configurable FPGA targets and portable project paths.
#
# Target      : Xilinx Artix-7
# Standard    : VHDL-2008
# Tools       : Vivado 2025.2 / Target compatibility with 2019.1
################################################################################

################################################################################
# Project configuration
################################################################################

set PROJECT_NAME "easy_TPU"

set DEFAULT_FPGA_PART "xc7a100tcsg324-1"

set SYNTH_TOP "TPU_top"
set SIM_TOP   "tb_TPU_top"

################################################################################
# Resolve repository paths
################################################################################

set SCRIPT_DIR [file dirname [file normalize [info script]]]

set ROOT_DIR [file normalize [file join $SCRIPT_DIR ../..]]

set SRC_DIR         [file join $ROOT_DIR src]
set TB_DIR          [file join $ROOT_DIR tb vhdl]
set CONSTRAINTS_DIR [file join $ROOT_DIR constraints]

set BUILD_DIR   [file join $ROOT_DIR build vivado]
set PROJECT_DIR [file join $BUILD_DIR $PROJECT_NAME]
set REPORTS_DIR [file join $ROOT_DIR reports]

set PROJECT_FILE [file join $PROJECT_DIR "${PROJECT_NAME}.xpr"]

################################################################################
# Logging utilities
################################################################################

proc log_info {message} {
    puts "\[INFO\] $message"
}

proc log_warning {message} {
    puts "\[WARNING\] $message"
}

proc log_error {message} {
    error "\[ERROR\] $message"
}

################################################################################
# Command-line usage
################################################################################

proc print_usage {} {

    puts ""
    puts "Usage:"
    puts "  vivado -mode batch -source create_project.tcl"
    puts "  vivado -mode batch -source create_project.tcl -tclargs \[options\]"
    puts ""
    puts "Options:"
    puts "  --part <device>    Select target FPGA part"
    puts "  --force            Overwrite existing project"
    puts "  --help             Display this message"
    puts ""
}

################################################################################
# Command-line argument parsing
################################################################################

set FPGA_PART $DEFAULT_FPGA_PART
set FORCE_PROJECT 0

for {set i 0} {$i < [llength $argv]} {incr i} {

    set arg [lindex $argv $i]

    switch -- $arg {

        "--part" {

            incr i

            if {$i >= [llength $argv]} {
                log_error "Missing FPGA part after --part"
            }

            set FPGA_PART [lindex $argv $i]
        }

        "--force" {

            set FORCE_PROJECT 1
        }

        "--help" {

            print_usage
            return
        }

        default {

            print_usage
            log_error "Unknown argument: $arg"
        }
    }
}

################################################################################
# Project summary
################################################################################

puts ""
puts "================================================================"
puts " easy_TPU - Vivado Project Creation"
puts "================================================================"
puts ""

log_info "Vivado version : [version -short]"
log_info "Project name   : $PROJECT_NAME"
log_info "FPGA part      : $FPGA_PART"
log_info "Repository     : $ROOT_DIR"
log_info "Project path   : $PROJECT_DIR"
log_info "Synthesis top  : $SYNTH_TOP"
log_info "Simulation top : $SIM_TOP"

puts ""

################################################################################
# RTL source definitions
################################################################################

set PKG_SRC [list \
    [file join $SRC_DIR pkg tpu_pkg.vhd] \
]

set COMPUTE_SRC [list \
    [file join $SRC_DIR compute tpu_mac.vhd] \
    [file join $SRC_DIR compute tpu_pe.vhd] \
    [file join $SRC_DIR compute tpu_compute_array.vhd] \
]

set MEMORY_SRC [list \
    [file join $SRC_DIR memory tpu_matrix_memory.vhd] \
    [file join $SRC_DIR memory tpu_memory_bank.vhd] \
]

set CONTROL_SRC [list \
    [file join $SRC_DIR control tpu_controller.vhd] \
]

set TOP_SRC [list \
    [file join $SRC_DIR TPU_top.vhd] \
]

set RTL_SRC [concat \
    $PKG_SRC \
    $COMPUTE_SRC \
    $MEMORY_SRC \
    $CONTROL_SRC \
    $TOP_SRC \
]

################################################################################
# VHDL testbench definitions
################################################################################

set TB_SRC [list \
    [file join $TB_DIR tb_tpu_mac.vhd] \
    [file join $TB_DIR tb_tpu_matrix_memory.vhd] \
    [file join $TB_DIR tb_tpu_pe.vhd] \
    [file join $TB_DIR tb_tpu_compute_array.vhd] \
    [file join $TB_DIR tb_tpu_memory_bank.vhd] \
    [file join $TB_DIR tb_tpu_controller.vhd] \
    [file join $TB_DIR tb_TPU_top.vhd] \
]

################################################################################
# Validate target FPGA
################################################################################

log_info "Checking target FPGA availability..."

if {[llength [get_parts -quiet $FPGA_PART]] != 1} {

    log_error "FPGA part '$FPGA_PART' is not available in this Vivado installation"
}

################################################################################
# Validate source files
################################################################################

log_info "Checking RTL sources..."

foreach source_file $RTL_SRC {

    if {![file isfile $source_file]} {

        log_error "Missing RTL source: $source_file"
    }

    log_info "Found: [file tail $source_file]"
}

log_info "Checking VHDL testbenches..."

foreach source_file $TB_SRC {

    if {![file isfile $source_file]} {

        log_error "Missing testbench: $source_file"
    }

    log_info "Found: [file tail $source_file]"
}

################################################################################
# Discover constraint files
################################################################################

set XDC_SRC [lsort [glob \
    -nocomplain \
    -directory $CONSTRAINTS_DIR \
    *.xdc \
]]

if {[llength $XDC_SRC] == 0} {

    log_warning "No XDC constraints found"
    log_warning "Timing constraints must be added before timing evaluation"

} else {

    foreach constraint_file $XDC_SRC {

        log_info "Found constraint: [file tail $constraint_file]"
    }
}

################################################################################
# Prepare output directories
################################################################################

file mkdir $BUILD_DIR
file mkdir $REPORTS_DIR

################################################################################
# Existing project protection
################################################################################

if {[file exists $PROJECT_FILE] && !$FORCE_PROJECT} {

    log_error "Project already exists. Use --force to recreate it"
}

################################################################################
# Create Vivado project
################################################################################

log_info "Creating Vivado project..."

if {$FORCE_PROJECT} {

    create_project \
        -force \
        $PROJECT_NAME \
        $PROJECT_DIR \
        -part $FPGA_PART

} else {

    create_project \
        $PROJECT_NAME \
        $PROJECT_DIR \
        -part $FPGA_PART
}

################################################################################
# Configure project properties
################################################################################

log_info "Configuring project properties..."

set_property target_language VHDL [current_project]

set_property simulator_language Mixed [current_project]

set_property target_simulator XSim [current_project]

set_property default_lib xil_defaultlib [current_project]

################################################################################
# Register RTL sources
################################################################################

log_info "Adding RTL sources..."

add_files \
    -norecurse \
    -fileset sources_1 \
    $RTL_SRC

set_property \
    FILE_TYPE {VHDL 2008} \
    [get_files -of_objects [get_filesets sources_1] *.vhd]

set_property \
    LIBRARY xil_defaultlib \
    [get_files -of_objects [get_filesets sources_1] *.vhd]

################################################################################
# Register simulation sources
################################################################################

log_info "Adding simulation sources..."

add_files \
    -norecurse \
    -fileset sim_1 \
    $TB_SRC

set_property \
    FILE_TYPE {VHDL 2008} \
    [get_files -of_objects [get_filesets sim_1] *.vhd]

set_property \
    LIBRARY xil_defaultlib \
    [get_files -of_objects [get_filesets sim_1] *.vhd]

################################################################################
# Register constraints
################################################################################

if {[llength $XDC_SRC] > 0} {

    log_info "Adding XDC constraints..."

    add_files \
        -norecurse \
        -fileset constrs_1 \
        $XDC_SRC
}

################################################################################
# Configure synthesis top
################################################################################

log_info "Setting synthesis top: $SYNTH_TOP"

set_property top $SYNTH_TOP [get_filesets sources_1]

################################################################################
# Configure simulation top
################################################################################

log_info "Setting simulation top: $SIM_TOP"

set_property top $SIM_TOP [get_filesets sim_1]

set_property top_lib xil_defaultlib [get_filesets sim_1]

set_property source_set sources_1 [get_filesets sim_1]

set_property \
    xsim.simulate.runtime 100us \
    [get_filesets sim_1]

################################################################################
# Update compilation order
################################################################################

log_info "Updating RTL compilation order..."

update_compile_order -fileset sources_1

log_info "Updating simulation compilation order..."

update_compile_order -fileset sim_1

################################################################################
# Export compilation order reports
################################################################################

set RTL_ORDER_REPORT \
    [file join $REPORTS_DIR rtl_compile_order.rpt]

set SIM_ORDER_REPORT \
    [file join $REPORTS_DIR sim_compile_order.rpt]

report_compile_order \
    -fileset sources_1 \
    -file $RTL_ORDER_REPORT

report_compile_order \
    -fileset sim_1 \
    -file $SIM_ORDER_REPORT

################################################################################
# Final project summary
################################################################################

puts ""
puts "================================================================"
puts " Project Creation Summary"
puts "================================================================"
puts ""

log_info "Project name    : $PROJECT_NAME"
log_info "FPGA part       : $FPGA_PART"
log_info "RTL sources     : [llength $RTL_SRC]"
log_info "Testbenches     : [llength $TB_SRC]"
log_info "XDC constraints : [llength $XDC_SRC]"
log_info "VHDL standard   : VHDL-2008"
log_info "Synthesis top   : $SYNTH_TOP"
log_info "Simulation top  : $SIM_TOP"
log_info "Project file    : $PROJECT_FILE"
log_info "Reports path    : $REPORTS_DIR"

puts ""

################################################################################
# Close project
################################################################################

close_project

puts "================================================================"
puts " EASY_TPU PROJECT CREATED SUCCESSFULLY"
puts "================================================================"
puts ""
