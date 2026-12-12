
################################################################################
# Project     : easy_TPU
# File        : implement.tcl
# Author      : Bruno Spies
# Created     : 2026-12-12
#
# Description :
#   Executes FPGA implementation from an existing synthesis checkpoint.
#   Performs optimization, placement, physical optimization and routing.
#   Generates post-implementation resource and timing reports,
#   routed checkpoints and CSV summaries for architectural benchmarks.
#
# Target      : Xilinx Artix-7
# Standard    : VHDL-2008
# Tools       : Vivado 2025.2 / Target compatibility with 2019.1
################################################################################

################################################################################
# Resolve repository paths
################################################################################

set SCRIPT_DIR [file dirname [file normalize [info script]]]
set ROOT_DIR [file normalize [file join $SCRIPT_DIR ../..]]

set SYNTH_REPORTS_DIR [file join $ROOT_DIR reports synthesis]
set IMPL_REPORTS_DIR  [file join $ROOT_DIR reports implementation]

################################################################################
# Default architecture configuration
################################################################################

set FPGA_PART "xc7a100tcsg324-1"

set M 4
set N 4
set P 4

set DATA_WIDTH 8

set DSP_COUNT 4
set PARALLELISM 2

set NUM_BANKS ""

set A_MEM_STYLE "auto"
set B_MEM_STYLE "auto"
set C_MEM_STYLE "auto"

set JOBS 2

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
    puts "  vivado -mode batch -source implement.tcl -tclargs \[options\]"
    puts ""
    puts "Architecture options:"
    puts "  --part <device>          Target FPGA"
    puts "  --m <integer>            Matrix A rows"
    puts "  --n <integer>            Inner matrix dimension"
    puts "  --p <integer>            Matrix B columns"
    puts "  --data-width <integer>   Input operand width"
    puts "  --dsp-count <integer>    Number of MAC units"
    puts "  --parallelism <integer> Number of processing elements"
    puts "  --num-banks <integer>    Number of memory banks"
    puts ""
    puts "Memory options:"
    puts "  --a-mem-style <style>    Matrix A memory style"
    puts "  --b-mem-style <style>    Matrix B memory style"
    puts "  --c-mem-style <style>    Matrix C memory style"
    puts ""
    puts "Execution options:"
    puts "  --jobs <integer>        Maximum requested thread count"
    puts "  --help                  Display this message"
    puts ""
}

################################################################################
# Command-line argument parsing
################################################################################

set OPTION_MAP [dict create \
    --part          FPGA_PART \
    --m             M \
    --n             N \
    --p             P \
    --data-width    DATA_WIDTH \
    --dsp-count     DSP_COUNT \
    --parallelism   PARALLELISM \
    --num-banks     NUM_BANKS \
    --a-mem-style   A_MEM_STYLE \
    --b-mem-style   B_MEM_STYLE \
    --c-mem-style   C_MEM_STYLE \
    --jobs          JOBS \
]

for {set i 0} {$i < [llength $argv]} {incr i} {

    set arg [lindex $argv $i]

    if {$arg eq "--help"} {

        print_usage
        return
    }

    if {![dict exists $OPTION_MAP $arg]} {

        print_usage
        log_error "Unknown argument: $arg"
    }

    incr i

    if {$i >= [llength $argv]} {

        log_error "Missing value after $arg"
    }

    set variable_name [dict get $OPTION_MAP $arg]

    set $variable_name [lindex $argv $i]
}

################################################################################
# Derive default parameters
################################################################################

if {$NUM_BANKS eq ""} {

    set NUM_BANKS $DSP_COUNT
}

################################################################################
# Validate configuration
################################################################################

foreach variable_name {
    M
    N
    P
    DATA_WIDTH
    DSP_COUNT
    PARALLELISM
    NUM_BANKS
    JOBS
} {

    set value [set $variable_name]

    if {![string is integer -strict $value] || $value <= 0} {

        log_error "$variable_name must be a positive integer"
    }
}

if {$DSP_COUNT < $PARALLELISM} {

    log_error "DSP_COUNT must be >= PARALLELISM"
}

if {$DSP_COUNT % $PARALLELISM != 0} {

    log_error "DSP_COUNT must be divisible by PARALLELISM"
}

if {$JOBS > 8} {

    log_error "JOBS must be between 1 and 8"
}

if {![regexp {^[A-Za-z0-9_-]+$} $FPGA_PART]} {

    log_error "Invalid FPGA part name"
}

set VALID_MEM_STYLES {
    auto
    block
    distributed
    registers
}

foreach variable_name {
    A_MEM_STYLE
    B_MEM_STYLE
    C_MEM_STYLE
} {

    set value [set $variable_name]

    if {[lsearch -exact $VALID_MEM_STYLES $value] < 0} {

        log_error "Invalid memory style for $variable_name: $value"
    }
}

################################################################################
# Generate configuration identifier
#
# Must match the identifier used by synthesize.tcl.
################################################################################

set CONFIG_ID [format \
    "m%d_n%d_p%d_w%d_dsp%d_pe%d_b%d_a-%s_b-%s_c-%s" \
    $M \
    $N \
    $P \
    $DATA_WIDTH \
    $DSP_COUNT \
    $PARALLELISM \
    $NUM_BANKS \
    $A_MEM_STYLE \
    $B_MEM_STYLE \
    $C_MEM_STYLE \
]

set SYNTH_CONFIG_DIR [file join \
    $SYNTH_REPORTS_DIR \
    $FPGA_PART \
    $CONFIG_ID \
]

set IMPL_CONFIG_DIR [file join \
    $IMPL_REPORTS_DIR \
    $FPGA_PART \
    $CONFIG_ID \
]

set SYNTH_CHECKPOINT [file join \
    $SYNTH_CONFIG_DIR synthesized.dcp \
]

set SYNTH_SUCCESS [file join \
    $SYNTH_CONFIG_DIR SUCCESS \
]

set SYNTH_SUMMARY [file join \
    $SYNTH_CONFIG_DIR summary.csv \
]

################################################################################
# Validate synthesis results
################################################################################

log_info "Checking synthesis results..."

if {![file isfile $SYNTH_SUCCESS]} {

    log_error "Synthesis success marker not found: $SYNTH_SUCCESS"
}

if {![file isfile $SYNTH_CHECKPOINT] ||
    [file size $SYNTH_CHECKPOINT] == 0} {

    log_error "Synthesis checkpoint missing or empty: $SYNTH_CHECKPOINT"
}

if {![file isfile $SYNTH_SUMMARY] ||
    [file size $SYNTH_SUMMARY] == 0} {

    log_error "Synthesis summary missing or empty: $SYNTH_SUMMARY"
}

################################################################################
# Prepare implementation output directory
################################################################################

file mkdir $IMPL_CONFIG_DIR

foreach filename {
    SUCCESS
    summary.csv
    routed.dcp
} {

    set old_file [file join $IMPL_CONFIG_DIR $filename]

    if {[file exists $old_file]} {

        file delete $old_file
    }
}

################################################################################
# Configure Vivado thread count
################################################################################

set_param general.maxThreads $JOBS

set VIVADO_VERSION [version -short]

################################################################################
# Print implementation configuration
################################################################################

puts ""
puts "================================================================"
puts " easy_TPU - Vivado Implementation"
puts "================================================================"
puts ""

log_info "Vivado version : $VIVADO_VERSION"
log_info "FPGA part      : $FPGA_PART"
log_info "Configuration  : $CONFIG_ID"

log_info "M              : $M"
log_info "N              : $N"
log_info "P              : $P"

log_info "DATA_WIDTH     : $DATA_WIDTH"
log_info "DSP_COUNT      : $DSP_COUNT"
log_info "PARALLELISM    : $PARALLELISM"
log_info "NUM_BANKS      : $NUM_BANKS"

log_info "A_MEM_STYLE    : $A_MEM_STYLE"
log_info "B_MEM_STYLE    : $B_MEM_STYLE"
log_info "C_MEM_STYLE    : $C_MEM_STYLE"

log_info "Threads        : $JOBS"

log_info "Checkpoint     : $SYNTH_CHECKPOINT"
log_info "Reports path   : $IMPL_CONFIG_DIR"

puts ""

################################################################################
# Open synthesized checkpoint
################################################################################

log_info "Opening synthesized checkpoint..."

open_checkpoint $SYNTH_CHECKPOINT

set CHECKPOINT_PART [get_property PART [current_design]]

if {$CHECKPOINT_PART ne $FPGA_PART} {

    log_error "Checkpoint FPGA part does not match requested part"
}

################################################################################
# Validate inherited timing constraints
#
# Timing constraints are already stored in the synthesis checkpoint.
# Do not reload timing.xdc and create duplicate clocks.
################################################################################

set SYS_CLOCK [get_clocks -quiet sys_clk]

if {[llength $SYS_CLOCK] != 1} {

    log_error "Primary clock sys_clk not found in synthesis checkpoint"
}

set CLOCK_PERIOD [get_property PERIOD $SYS_CLOCK]

set TARGET_FREQ [expr {
    1000.0 / $CLOCK_PERIOD
}]

log_info "Clock period     : $CLOCK_PERIOD ns"
log_info "Target frequency : [format %.3f $TARGET_FREQ] MHz"

################################################################################
# Start implementation timer
################################################################################

set IMPL_START_TIME [clock seconds]

################################################################################
# Step 1: Logical optimization
################################################################################

log_info "Starting logical optimization..."

set STEP_START [clock seconds]

opt_design

set OPT_TIME [expr {
    [clock seconds] - $STEP_START
}]

log_info "Logical optimization completed in ${OPT_TIME}s"

################################################################################
# Step 2: Placement
################################################################################

log_info "Starting placement..."

set STEP_START [clock seconds]

place_design

set PLACE_TIME [expr {
    [clock seconds] - $STEP_START
}]

log_info "Placement completed in ${PLACE_TIME}s"

################################################################################
# Step 3: Physical optimization
################################################################################

log_info "Starting physical optimization..."

set STEP_START [clock seconds]

phys_opt_design

set PHYS_OPT_TIME [expr {
    [clock seconds] - $STEP_START
}]

log_info "Physical optimization completed in ${PHYS_OPT_TIME}s"

################################################################################
# Step 4: Routing
################################################################################

log_info "Starting routing..."

set STEP_START [clock seconds]

route_design

set ROUTE_TIME [expr {
    [clock seconds] - $STEP_START
}]

log_info "Routing completed in ${ROUTE_TIME}s"

set IMPL_ELAPSED [expr {
    [clock seconds] - $IMPL_START_TIME
}]

################################################################################
# Validate routing status
################################################################################

log_info "Validating routing status..."

report_route_status \
    -file [file join $IMPL_CONFIG_DIR route_status.rpt]

set ROUTED_FULLY [report_route_status \
    -boolean_check ROUTED_FULLY \
]

set ROUTING_ERRORS [report_route_status \
    -boolean_check ERRORS_IN_ROUTES \
]

if {!$ROUTED_FULLY || $ROUTING_ERRORS} {

    log_error "Design routing did not complete successfully"
}

log_info "Design fully routed"

################################################################################
# Generate utilization reports
################################################################################

log_info "Generating utilization reports..."

set UTILIZATION_REPORT [file join \
    $IMPL_CONFIG_DIR utilization.rpt \
]

report_utilization \
    -file $UTILIZATION_REPORT

report_utilization \
    -hierarchical \
    -file [file join \
        $IMPL_CONFIG_DIR utilization_hierarchical.rpt \
    ]

################################################################################
# Generate timing reports
################################################################################

log_info "Generating post-route timing reports..."

report_timing_summary \
    -file [file join \
        $IMPL_CONFIG_DIR timing_summary.rpt \
    ]

report_timing \
    -delay_type max \
    -max_paths 10 \
    -file [file join \
        $IMPL_CONFIG_DIR timing_setup.rpt \
    ]

report_timing \
    -delay_type min \
    -max_paths 10 \
    -file [file join \
        $IMPL_CONFIG_DIR timing_hold.rpt \
    ]

report_clocks \
    -file [file join \
        $IMPL_CONFIG_DIR clocks.rpt \
    ]

check_timing \
    -verbose \
    -file [file join \
        $IMPL_CONFIG_DIR check_timing.rpt \
    ]

################################################################################
# Generate design rule check report
#
# Board-level constraints are intentionally incomplete.
# Missing pin assignments and I/O standards may produce DRC violations.
################################################################################

log_info "Generating DRC report..."

report_drc \
    -file [file join \
        $IMPL_CONFIG_DIR drc.rpt \
    ]

################################################################################
# Optional RAM utilization report
################################################################################

if {[llength [info commands report_ram_utilization]] > 0} {

    if {[catch {

        report_ram_utilization \
            -file [file join \
                $IMPL_CONFIG_DIR ram_utilization.rpt \
            ]

    } ram_error]} {

        log_warning "RAM utilization report unavailable: $ram_error"
    }
}

################################################################################
# Extract physical primitive counts
################################################################################

set USED_DSPS [llength [get_cells \
    -quiet \
    -hierarchical \
    -filter {REF_NAME == DSP48E1} \
]]

set USED_BRAM18 [llength [get_cells \
    -quiet \
    -hierarchical \
    -filter {REF_NAME == RAMB18E1} \
]]

set USED_BRAM36 [llength [get_cells \
    -quiet \
    -hierarchical \
    -filter {REF_NAME == RAMB36E1} \
]]

set BRAM36_EQUIVALENT [expr {
    $USED_BRAM36 + $USED_BRAM18 / 2.0
}]

################################################################################
# Parse utilization report
################################################################################

proc extract_utilization {report_text possible_labels} {

    foreach line [split $report_text "\n"] {

        set fields [split $line "|"]

        if {[llength $fields] < 4} {

            continue
        }

        set label [string trim [lindex $fields 1]]

        set label [string trimright $label "* "]

        foreach expected_label $possible_labels {

            if {$label eq $expected_label} {

                set value [string trim [lindex $fields 2]]

                set value [string map {"," ""} $value]

                if {[string is double -strict $value]} {

                    return $value
                }
            }
        }
    }

    return "N/A"
}

set report_handle [open $UTILIZATION_REPORT r]

set UTIL_TEXT [read $report_handle]

close $report_handle

set USED_LUTS [extract_utilization \
    $UTIL_TEXT \
    [list "Slice LUTs" "CLB LUTs"] \
]

set USED_LOGIC_LUTS [extract_utilization \
    $UTIL_TEXT \
    [list "LUT as Logic"] \
]

set USED_MEMORY_LUTS [extract_utilization \
    $UTIL_TEXT \
    [list "LUT as Memory"] \
]

set USED_LUTRAM [extract_utilization \
    $UTIL_TEXT \
    [list "LUT as Distributed RAM"] \
]

set USED_REGISTERS [extract_utilization \
    $UTIL_TEXT \
    [list "Slice Registers" "CLB Registers"] \
]

set USED_FFS [extract_utilization \
    $UTIL_TEXT \
    [list "Register as Flip Flop"] \
]

set USED_BRAM_TILES [extract_utilization \
    $UTIL_TEXT \
    [list "Block RAM Tile"] \
]

foreach variable_name {
    USED_LUTS
    USED_LOGIC_LUTS
    USED_MEMORY_LUTS
    USED_LUTRAM
    USED_REGISTERS
    USED_FFS
    USED_BRAM_TILES
} {

    if {[set $variable_name] eq "N/A"} {

        log_warning "Could not extract $variable_name from report"
    }
}

################################################################################
# Extract post-route timing
#
# Only internal paths belonging to sys_clk are considered here.
################################################################################

set SYS_CLOCK [get_clocks sys_clk]

set SETUP_PATH [get_timing_paths \
    -quiet \
    -delay_type max \
    -max_paths 1 \
    -from $SYS_CLOCK \
    -to $SYS_CLOCK \
]

set HOLD_PATH [get_timing_paths \
    -quiet \
    -delay_type min \
    -max_paths 1 \
    -from $SYS_CLOCK \
    -to $SYS_CLOCK \
]

set WNS "N/A"
set WHS "N/A"

if {[llength $SETUP_PATH] > 0} {

    set WNS [get_property SLACK [lindex $SETUP_PATH 0]]
}

if {[llength $HOLD_PATH] > 0} {

    set WHS [get_property SLACK [lindex $HOLD_PATH 0]]
}

################################################################################
# Estimate internal maximum frequency
################################################################################

set ESTIMATED_PERIOD "N/A"
set ESTIMATED_FMAX "N/A"

if {[string is double -strict $WNS]} {

    set ESTIMATED_PERIOD [expr {
        $CLOCK_PERIOD - $WNS
    }]

    if {$ESTIMATED_PERIOD > 0.0} {

        set ESTIMATED_FMAX [format %.3f [expr {
            1000.0 / $ESTIMATED_PERIOD
        }]]
    }
}

################################################################################
# Assess internal timing closure
################################################################################

set TIMING_STATUS "UNKNOWN"

if {[string is double -strict $WNS] &&
    [string is double -strict $WHS]} {

    if {$WNS >= 0.0 && $WHS >= 0.0} {

        set TIMING_STATUS "MET"

    } else {

        set TIMING_STATUS "VIOLATED"
    }
}

################################################################################
# Extract critical setup path information
################################################################################

set CRITICAL_STARTPOINT "N/A"
set CRITICAL_ENDPOINT   "N/A"

if {[llength $SETUP_PATH] > 0} {

    set CRITICAL_STARTPOINT [get_property \
        STARTPOINT_PIN \
        [lindex $SETUP_PATH 0] \
    ]

    set CRITICAL_ENDPOINT [get_property \
        ENDPOINT_PIN \
        [lindex $SETUP_PATH 0] \
    ]
}

################################################################################
# Save routed checkpoint
################################################################################

log_info "Writing routed checkpoint..."

write_checkpoint \
    -force \
    [file join $IMPL_CONFIG_DIR routed.dcp]

################################################################################
# CSV formatting utility
################################################################################

proc write_csv_row {handle values} {

    set escaped_values {}

    foreach value $values {

        set escaped [string map \
            [list "\"" "\"\""] \
            $value \
        ]

        if {[regexp {[,"\n\r]} $value]} {

            set escaped "\"$escaped\""
        }

        lappend escaped_values $escaped
    }

    puts $handle [join $escaped_values ","]
}

################################################################################
# Export CSV summary
################################################################################

log_info "Exporting implementation CSV summary..."

set CSV_HEADER [list \
    vivado_version \
    fpga_part \
    configuration \
    m \
    n \
    p \
    data_width \
    dsp_requested \
    parallelism \
    num_banks \
    a_mem_style \
    b_mem_style \
    c_mem_style \
    dsp_used \
    lut_total \
    lut_logic \
    lut_memory \
    lutram_luts \
    registers \
    flip_flops \
    bram18 \
    bram36 \
    bram36_equivalent \
    bram_tiles \
    clock_period_ns \
    target_freq_mhz \
    setup_slack_ns \
    hold_slack_ns \
    estimated_fmax_mhz \
    timing_status \
    routed_fully \
    routing_errors \
    critical_startpoint \
    critical_endpoint \
    optimization_time_s \
    placement_time_s \
    physical_optimization_time_s \
    routing_time_s \
    implementation_time_s \
]

set CSV_VALUES [list \
    $VIVADO_VERSION \
    $FPGA_PART \
    $CONFIG_ID \
    $M \
    $N \
    $P \
    $DATA_WIDTH \
    $DSP_COUNT \
    $PARALLELISM \
    $NUM_BANKS \
    $A_MEM_STYLE \
    $B_MEM_STYLE \
    $C_MEM_STYLE \
    $USED_DSPS \
    $USED_LUTS \
    $USED_LOGIC_LUTS \
    $USED_MEMORY_LUTS \
    $USED_LUTRAM \
    $USED_REGISTERS \
    $USED_FFS \
    $USED_BRAM18 \
    $USED_BRAM36 \
    $BRAM36_EQUIVALENT \
    $USED_BRAM_TILES \
    $CLOCK_PERIOD \
    [format %.3f $TARGET_FREQ] \
    $WNS \
    $WHS \
    $ESTIMATED_FMAX \
    $TIMING_STATUS \
    $ROUTED_FULLY \
    $ROUTING_ERRORS \
    $CRITICAL_STARTPOINT \
    $CRITICAL_ENDPOINT \
    $OPT_TIME \
    $PLACE_TIME \
    $PHYS_OPT_TIME \
    $ROUTE_TIME \
    $IMPL_ELAPSED \
]

set CSV_FILE [file join \
    $IMPL_CONFIG_DIR summary.csv \
]

set csv_handle [open $CSV_FILE w]

write_csv_row $csv_handle $CSV_HEADER

write_csv_row $csv_handle $CSV_VALUES

close $csv_handle

################################################################################
# Print final summary
################################################################################

puts ""
puts "================================================================"
puts " Implementation Results"
puts "================================================================"
puts ""

log_info "Configuration      : $CONFIG_ID"

log_info "DSP requested      : $DSP_COUNT"
log_info "DSP48E1 used        : $USED_DSPS"

log_info "Total LUTs         : $USED_LUTS"
log_info "Logic LUTs         : $USED_LOGIC_LUTS"
log_info "Memory LUTs        : $USED_MEMORY_LUTS"
log_info "LUTRAM LUTs        : $USED_LUTRAM"

log_info "Registers          : $USED_REGISTERS"
log_info "Flip-flops         : $USED_FFS"

log_info "RAMB18E1           : $USED_BRAM18"
log_info "RAMB36E1           : $USED_BRAM36"
log_info "BRAM36 equivalent  : $BRAM36_EQUIVALENT"
log_info "BRAM tiles         : $USED_BRAM_TILES"

log_info "Clock period       : $CLOCK_PERIOD ns"
log_info "Target frequency   : [format %.3f $TARGET_FREQ] MHz"

log_info "Setup slack        : $WNS ns"
log_info "Hold slack         : $WHS ns"

log_info "Estimated Fmax     : $ESTIMATED_FMAX MHz"
log_info "Internal timing    : $TIMING_STATUS"

log_info "Fully routed       : $ROUTED_FULLY"
log_info "Routing errors     : $ROUTING_ERRORS"

log_info "Critical startpoint: $CRITICAL_STARTPOINT"
log_info "Critical endpoint  : $CRITICAL_ENDPOINT"

log_info "Optimization time  : ${OPT_TIME}s"
log_info "Placement time     : ${PLACE_TIME}s"
log_info "Physical opt. time : ${PHYS_OPT_TIME}s"
log_info "Routing time       : ${ROUTE_TIME}s"
log_info "Implementation time: ${IMPL_ELAPSED}s"

log_info "CSV summary        : $CSV_FILE"
log_info "Reports directory  : $IMPL_CONFIG_DIR"

################################################################################
# Print warnings without discarding valid experimental results
################################################################################

if {$USED_DSPS != $DSP_COUNT} {

    log_warning "Physical DSP count differs from requested MAC count"
}

switch -- $TIMING_STATUS {

    "MET" {

        log_info "Internal setup and hold requirements met"
    }

    "VIOLATED" {

        log_warning "Internal timing requirements not met"
        log_warning "Results retained for architectural analysis"
    }

    default {

        log_warning "Internal timing status could not be determined"
    }
}

################################################################################
# Close design
################################################################################

close_design

################################################################################
# Write success marker
#
# SUCCESS indicates successful implementation and report generation.
# It does not imply timing closure or bitstream readiness.
################################################################################

set success_handle [open \
    [file join $IMPL_CONFIG_DIR SUCCESS] \
    w \
]

puts $success_handle "Implementation completed successfully"

puts $success_handle "Internal timing status: $TIMING_STATUS"

close $success_handle

puts ""
puts "================================================================"
puts " EASY_TPU IMPLEMENTATION COMPLETED SUCCESSFULLY"
puts "================================================================"
puts ""