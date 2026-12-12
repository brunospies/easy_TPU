
################################################################################
# Project     : easy_TPU
# File        : synthesize.tcl
# Author      : Bruno Spies
# Created     : 2026-12-12
#
# Description :
#   Executes Vivado synthesis for a configurable easy_TPU architecture.
#   Generates resource utilization and timing reports, exports synthesis
#   checkpoints and produces CSV summaries for architectural benchmarks.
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

set PROJECT_NAME "easy_TPU"

set BUILD_DIR [file join $ROOT_DIR build vivado]

set PROJECT_DIR [file join $BUILD_DIR $PROJECT_NAME]

set PROJECT_FILE \
    [file join $PROJECT_DIR "${PROJECT_NAME}.xpr"]

set REPORTS_DIR [file join $ROOT_DIR reports synthesis]

################################################################################
# Default architecture configuration
################################################################################

set M 4
set N 4
set P 4

set DATA_WIDTH 8

set DSP_COUNT 4
set PARALLELISM 2

# Automatically derived from DSP_COUNT unless explicitly configured.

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
    puts "  vivado -mode batch -source synthesize.tcl -tclargs \[options\]"
    puts ""
    puts "Architecture options:"
    puts "  --m <integer>             Matrix A rows"
    puts "  --n <integer>             Inner matrix dimension"
    puts "  --p <integer>             Matrix B columns"
    puts "  --data-width <integer>    Input operand width"
    puts "  --dsp-count <integer>     Number of MAC units"
    puts "  --parallelism <integer>  Number of processing elements"
    puts "  --num-banks <integer>     Number of input memory banks"
    puts ""
    puts "Memory options:"
    puts "  --a-mem-style <style>     Matrix A memory style"
    puts "  --b-mem-style <style>     Matrix B memory style"
    puts "  --c-mem-style <style>     Matrix C memory style"
    puts ""
    puts "  Supported styles: auto, block, distributed, registers"
    puts ""
    puts "Execution options:"
    puts "  --jobs <integer>         Number of parallel run jobs"
    puts "  --help                   Display this message"
    puts ""
}

################################################################################
# Command-line argument parsing
################################################################################

set OPTION_MAP [dict create \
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
# Configuration validation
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
# Utility functions
################################################################################

proc clog2 {value} {

    set result 0

    set value [expr {$value - 1}]

    while {$value > 0} {

        set value [expr {$value / 2}]

        incr result
    }

    return $result
}

proc ceil_div {numerator denominator} {

    return [expr {
        1 + ($numerator - 1) / $denominator
    }]
}

################################################################################
# Derived architecture parameters
################################################################################

set ACC_WIDTH [expr {
    2 * $DATA_WIDTH + [clog2 $N]
}]

set MACS_PER_PE [expr {
    $DSP_COUNT / $PARALLELISM
}]

set A_DEPTH [expr {$M * $N}]
set B_DEPTH [expr {$N * $P}]
set C_DEPTH [expr {$M * $P}]

set NUM_BATCHES [ceil_div $C_DEPTH $PARALLELISM]

set IDEAL_ROUNDS [expr {
    $NUM_BATCHES * [ceil_div $N $MACS_PER_PE]
}]

set IDEAL_CYCLES [expr {
    $NUM_BATCHES + 2 * $IDEAL_ROUNDS + $C_DEPTH
}]

set TOTAL_MACS [expr {
    $M * $N * $P
}]

################################################################################
# Check project availability
################################################################################

if {![file isfile $PROJECT_FILE]} {

    log_error "Vivado project not found: $PROJECT_FILE"
}

################################################################################
# Open Vivado project
################################################################################

log_info "Opening Vivado project..."

open_project $PROJECT_FILE

set FPGA_PART [get_property PART [current_project]]

set VIVADO_VERSION [version -short]

################################################################################
# Generate configuration identifier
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

set CONFIG_REPORT_DIR [file join \
    $REPORTS_DIR \
    $FPGA_PART \
    $CONFIG_ID \
]

file mkdir $CONFIG_REPORT_DIR

# Remove previous success markers and summaries for this configuration.

foreach filename {SUCCESS summary.csv} {

    set old_file [file join $CONFIG_REPORT_DIR $filename]

    if {[file exists $old_file]} {

        file delete $old_file
    }
}

################################################################################
# Print synthesis configuration
################################################################################

puts ""
puts "================================================================"
puts " easy_TPU - Vivado Synthesis"
puts "================================================================"
puts ""

log_info "Vivado version : $VIVADO_VERSION"
log_info "FPGA part      : $FPGA_PART"

log_info "M              : $M"
log_info "N              : $N"
log_info "P              : $P"

log_info "DATA_WIDTH     : $DATA_WIDTH"
log_info "ACC_WIDTH      : $ACC_WIDTH"

log_info "DSP_COUNT      : $DSP_COUNT"
log_info "PARALLELISM    : $PARALLELISM"
log_info "MACS_PER_PE    : $MACS_PER_PE"
log_info "NUM_BANKS      : $NUM_BANKS"

log_info "A_MEM_STYLE    : $A_MEM_STYLE"
log_info "B_MEM_STYLE    : $B_MEM_STYLE"
log_info "C_MEM_STYLE    : $C_MEM_STYLE"

log_info "Ideal cycles   : $IDEAL_CYCLES"
log_info "MAC operations : $TOTAL_MACS"

log_info "Jobs           : $JOBS"
log_info "Configuration  : $CONFIG_ID"
log_info "Reports path   : $CONFIG_REPORT_DIR"

puts ""

################################################################################
# Configure synthesis top
################################################################################

set SOURCE_SET [get_filesets sources_1]

set_property TOP TPU_top $SOURCE_SET

################################################################################
# Configure VHDL generics
################################################################################

set GENERIC_LIST [list \
    "M=$M" \
    "N=$N" \
    "P=$P" \
    "DATA_WIDTH=$DATA_WIDTH" \
    "DSP_COUNT=$DSP_COUNT" \
    "PARALLELISM=$PARALLELISM" \
    "NUM_BANKS=$NUM_BANKS" \
    "A_MEM_STYLE=$A_MEM_STYLE" \
    "B_MEM_STYLE=$B_MEM_STYLE" \
    "C_MEM_STYLE=$C_MEM_STYLE" \
]

log_info "Applying top-level generics..."

set_property GENERIC $GENERIC_LIST $SOURCE_SET

log_info "Active generics:"

foreach generic_value [get_property GENERIC $SOURCE_SET] {

    log_info "  $generic_value"
}

################################################################################
# Validate timing constraints
################################################################################

set XDC_FILES [get_files \
    -quiet \
    -of_objects [get_filesets constrs_1] \
    -filter {FILE_TYPE == XDC} \
]

if {[llength $XDC_FILES] == 0} {

    log_error "No XDC constraints found. Recreate the project first."
}

################################################################################
# Update source compilation order
################################################################################

log_info "Updating compilation order..."

update_compile_order -fileset sources_1

################################################################################
# Reset previous synthesis run
################################################################################

set SYNTH_RUN [get_runs synth_1]

if {[llength $SYNTH_RUN] != 1} {

    log_error "Synthesis run synth_1 not found"
}

log_info "Resetting previous synthesis run..."

reset_run synth_1

################################################################################
# Execute synthesis
################################################################################

log_info "Starting synthesis..."

set SYNTH_START_TIME [clock seconds]

launch_runs synth_1 -jobs $JOBS

wait_on_run synth_1

set SYNTH_END_TIME [clock seconds]

set SYNTH_ELAPSED [expr {
    $SYNTH_END_TIME - $SYNTH_START_TIME
}]

################################################################################
# Validate synthesis status
################################################################################

set SYNTH_STATUS [get_property STATUS $SYNTH_RUN]

set SYNTH_PROGRESS [get_property PROGRESS $SYNTH_RUN]

log_info "Synthesis status   : $SYNTH_STATUS"
log_info "Synthesis progress : $SYNTH_PROGRESS"
log_info "Synthesis time     : ${SYNTH_ELAPSED}s"

if {$SYNTH_PROGRESS ne "100%" ||
    ![string match "*Complete*" $SYNTH_STATUS] ||
    [string match -nocase "*error*" $SYNTH_STATUS]} {

    log_error "Synthesis did not complete successfully"
}

################################################################################
# Open synthesized design
################################################################################

log_info "Opening synthesized design..."

open_run synth_1

################################################################################
# Validate primary clock
################################################################################

set SYS_CLOCK [get_clocks -quiet sys_clk]

if {[llength $SYS_CLOCK] != 1} {

    log_error "Primary clock sys_clk not found in synthesized design"
}

set CLOCK_PERIOD [get_property PERIOD $SYS_CLOCK]

set TARGET_FREQ [expr {
    1000.0 / $CLOCK_PERIOD
}]

log_info "Clock period     : $CLOCK_PERIOD ns"

log_info "Target frequency : [format %.3f $TARGET_FREQ] MHz"

################################################################################
# Generate utilization reports
################################################################################

log_info "Generating utilization reports..."

set UTILIZATION_REPORT [file join \
    $CONFIG_REPORT_DIR utilization.rpt \
]

report_utilization \
    -file $UTILIZATION_REPORT

report_utilization \
    -hierarchical \
    -file [file join \
        $CONFIG_REPORT_DIR utilization_hierarchical.rpt \
    ]

################################################################################
# Generate timing reports
################################################################################

log_info "Generating timing reports..."

report_timing_summary \
    -file [file join \
        $CONFIG_REPORT_DIR timing_summary.rpt \
    ]

report_timing \
    -delay_type max \
    -max_paths 10 \
    -file [file join \
        $CONFIG_REPORT_DIR timing_setup.rpt \
    ]

report_timing \
    -delay_type min \
    -max_paths 10 \
    -file [file join \
        $CONFIG_REPORT_DIR timing_hold.rpt \
    ]

report_clocks \
    -file [file join \
        $CONFIG_REPORT_DIR clocks.rpt \
    ]

################################################################################
# Optional RAM utilization report
#
# Availability may depend on the Vivado version.
################################################################################

if {[llength [info commands report_ram_utilization]] > 0} {

    if {[catch {

        report_ram_utilization \
            -file [file join \
                $CONFIG_REPORT_DIR ram_utilization.rpt \
            ]

    } ram_error]} {

        log_warning "RAM utilization report unavailable: $ram_error"
    }
}

################################################################################
# Extract physical primitive counts
################################################################################

log_info "Extracting physical resource counts..."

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
#
# Use report values rather than counting individual LUT primitives.
# Distributed RAM primitives may occupy multiple physical LUTs.
################################################################################

proc extract_utilization {report_text possible_labels} {

    foreach line [split $report_text "\n"] {

        set fields [split $line "|"]

        if {[llength $fields] < 4} {

            continue
        }

        set label [string trim [lindex $fields 1]]

        # Some Vivado versions append an asterisk to resource names.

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
# Extract post-synthesis timing estimates
################################################################################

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
#
# This is a post-synthesis approximation, not a routed Fmax.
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
# Validate expected DSP utilization
################################################################################

if {$USED_DSPS != $DSP_COUNT} {

    log_warning "Requested MAC units : $DSP_COUNT"
    log_warning "Physical DSP48E1s   : $USED_DSPS"
    log_warning "Physical DSP utilization differs from requested MAC count"

} else {

    log_info "Physical DSP count matches requested MAC count"
}

################################################################################
# Copy synthesis run log
################################################################################

set RUN_DIR [get_property DIRECTORY $SYNTH_RUN]

set RUN_LOG [file join $RUN_DIR runme.log]

if {[file isfile $RUN_LOG]} {

    file copy -force \
        $RUN_LOG \
        [file join $CONFIG_REPORT_DIR synthesis.log]
}

################################################################################
# Save synthesized checkpoint
################################################################################

log_info "Writing synthesis checkpoint..."

write_checkpoint \
    -force \
    [file join $CONFIG_REPORT_DIR synthesized.dcp]

################################################################################
# Export CSV summary
################################################################################

log_info "Exporting CSV summary..."

set CSV_HEADER [list \
    vivado_version \
    fpga_part \
    configuration \
    m \
    n \
    p \
    data_width \
    acc_width \
    dsp_requested \
    parallelism \
    macs_per_pe \
    num_banks \
    a_mem_style \
    b_mem_style \
    c_mem_style \
    mac_operations \
    ideal_cycles \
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
    synthesis_time_s \
]

set CSV_VALUES [list \
    $VIVADO_VERSION \
    $FPGA_PART \
    $CONFIG_ID \
    $M \
    $N \
    $P \
    $DATA_WIDTH \
    $ACC_WIDTH \
    $DSP_COUNT \
    $PARALLELISM \
    $MACS_PER_PE \
    $NUM_BANKS \
    $A_MEM_STYLE \
    $B_MEM_STYLE \
    $C_MEM_STYLE \
    $TOTAL_MACS \
    $IDEAL_CYCLES \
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
    $SYNTH_ELAPSED \
]

set CSV_FILE [file join \
    $CONFIG_REPORT_DIR summary.csv \
]

set csv_handle [open $CSV_FILE w]

puts $csv_handle [join $CSV_HEADER ","]

puts $csv_handle [join $CSV_VALUES ","]

close $csv_handle

################################################################################
# Print final summary
################################################################################

puts ""
puts "================================================================"
puts " Synthesis Results"
puts "================================================================"
puts ""

log_info "Configuration     : $CONFIG_ID"

log_info "DSP requested     : $DSP_COUNT"
log_info "DSP48E1 used       : $USED_DSPS"

log_info "Total LUTs        : $USED_LUTS"
log_info "Logic LUTs        : $USED_LOGIC_LUTS"
log_info "Memory LUTs       : $USED_MEMORY_LUTS"
log_info "LUTRAM LUTs       : $USED_LUTRAM"

log_info "Registers         : $USED_REGISTERS"
log_info "Flip-flops        : $USED_FFS"

log_info "RAMB18E1          : $USED_BRAM18"
log_info "RAMB36E1          : $USED_BRAM36"
log_info "BRAM36 equivalent : $BRAM36_EQUIVALENT"
log_info "BRAM tiles        : $USED_BRAM_TILES"

log_info "Clock period      : $CLOCK_PERIOD ns"
log_info "Target frequency  : [format %.3f $TARGET_FREQ] MHz"

log_info "Setup slack       : $WNS ns"
log_info "Hold slack        : $WHS ns"

log_info "Estimated Fmax    : $ESTIMATED_FMAX MHz"

log_info "Ideal cycles      : $IDEAL_CYCLES"
log_info "MAC operations    : $TOTAL_MACS"

log_info "Synthesis time    : ${SYNTH_ELAPSED}s"

log_info "CSV summary       : $CSV_FILE"
log_info "Reports directory : $CONFIG_REPORT_DIR"

################################################################################
# Timing assessment
################################################################################

if {[string is double -strict $WNS]} {

    if {$WNS < 0.0} {

        log_warning "Post-synthesis internal setup timing violation"

    } else {

        log_info "Post-synthesis internal setup timing requirement met"
    }
}

if {[string is double -strict $WHS]} {

    if {$WHS < 0.0} {

        log_warning "Post-synthesis internal hold timing violation"
    }
}

################################################################################
# Close project
################################################################################

close_design

close_project

################################################################################
# Write success marker
################################################################################

set success_handle [open \
    [file join $CONFIG_REPORT_DIR SUCCESS] \
    w \
]

puts $success_handle "Synthesis completed successfully"

close $success_handle

puts ""
puts "================================================================"
puts " EASY_TPU SYNTHESIS COMPLETED SUCCESSFULLY"
puts "================================================================"
puts ""
