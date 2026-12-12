
################################################################################
# Project     : easy_TPU
# File        : archive_project.tcl
# Author      : Bruno Spies
# Created     : 2026-12-12
#
# Description :
#   Restores the default easy_TPU architecture configuration
#   and generates a portable Vivado project archive for delivery.
#   Excludes generated synthesis and implementation run results
#   to reduce archive size.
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

set PROJECT_FILE [file join \
    $PROJECT_DIR \
    "${PROJECT_NAME}.xpr" \
]

set DELIVERY_DIR [file join $ROOT_DIR delivery]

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
# Command-line options
################################################################################

set FORCE_ARCHIVE 0

foreach arg $argv {

    switch -- $arg {

        "--force" {

            set FORCE_ARCHIVE 1
        }

        "--help" {

            puts ""
            puts "Usage:"
            puts "  vivado -mode batch -source archive_project.tcl"
            puts ""
            puts "Options:"
            puts "  --force    Overwrite existing archive"
            puts "  --help     Display this message"
            puts ""

            return
        }

        default {

            log_error "Unknown argument: $arg"
        }
    }
}

################################################################################
# Validate project availability
################################################################################

if {![file isfile $PROJECT_FILE]} {

    log_error "Vivado project not found: $PROJECT_FILE"
}

################################################################################
# Prepare delivery directory
################################################################################

file mkdir $DELIVERY_DIR

set VIVADO_VERSION [version -short]

set ARCHIVE_FILE [file join \
    $DELIVERY_DIR \
    "${PROJECT_NAME}_vivado_${VIVADO_VERSION}.zip" \
]

set PROJECT_TCL_FILE [file join \
    $DELIVERY_DIR \
    "${PROJECT_NAME}_recreate.tcl" \
]

set MANIFEST_FILE [file join \
    $DELIVERY_DIR \
    manifest.txt \
]

################################################################################
# Protect existing delivery files
################################################################################

if {!$FORCE_ARCHIVE} {

    foreach output_file [list \
        $ARCHIVE_FILE \
        $PROJECT_TCL_FILE \
        $MANIFEST_FILE \
    ] {

        if {[file exists $output_file]} {

            log_error "Delivery file already exists: $output_file. Use --force."
        }
    }
}

################################################################################
# Print archive configuration
################################################################################

puts ""
puts "================================================================"
puts " easy_TPU - Vivado Project Archive"
puts "================================================================"
puts ""

log_info "Vivado version : $VIVADO_VERSION"
log_info "Repository     : $ROOT_DIR"
log_info "Project file   : $PROJECT_FILE"
log_info "Delivery path  : $DELIVERY_DIR"
log_info "Archive file   : $ARCHIVE_FILE"

################################################################################
# Open project
################################################################################

log_info "Opening Vivado project..."

open_project $PROJECT_FILE

set FPGA_PART [get_property PART [current_project]]

log_info "FPGA part: $FPGA_PART"

################################################################################
# Restore default architecture configuration
#
# The project may contain generics from the last synthesis experiment.
# Remove the overrides and use the original VHDL defaults.
################################################################################

set SOURCE_SET [get_filesets sources_1]

log_info "Restoring default architecture configuration..."

set_property TOP TPU_top $SOURCE_SET

set_property GENERIC {} $SOURCE_SET

################################################################################
# Restore default simulation configuration
################################################################################

set SIM_SET [get_filesets sim_1]

set_property TOP tb_TPU_top $SIM_SET

set_property GENERIC {} $SIM_SET

set_property \
    xsim.simulate.runtime 100us \
    $SIM_SET

################################################################################
# Validate project constraints
################################################################################

set XDC_FILES [get_files \
    -quiet \
    -of_objects [get_filesets constrs_1] \
    -filter {FILE_TYPE == XDC} \
]

if {[llength $XDC_FILES] == 0} {

    log_error "Project does not contain XDC constraints"
}

foreach constraint_file $XDC_FILES {

    log_info "Constraint: [file tail $constraint_file]"
}

################################################################################
# Update compilation order
################################################################################

log_info "Updating compilation order..."

update_compile_order -fileset sources_1

update_compile_order -fileset sim_1

################################################################################
# Verify source file availability
################################################################################

log_info "Checking project source files..."

foreach source_file [get_files -quiet] {

    if {![file exists $source_file]} {

        log_error "Missing project source: $source_file"
    }
}

################################################################################
# Export project recreation script
#
# This generated script is an additional reproduction mechanism.
# The manually maintained create_project.tcl remains the preferred
# entry point for cross-version project recreation.
################################################################################

log_info "Exporting project recreation Tcl script..."

if {$FORCE_ARCHIVE} {

    write_project_tcl -force $PROJECT_TCL_FILE

} else {

    write_project_tcl $PROJECT_TCL_FILE
}

################################################################################
# Generate Vivado project archive
#
# Exclude generated run results to keep the archive lightweight.
# Experimental reports remain in the repository reports directory.
################################################################################

log_info "Creating Vivado project archive..."

if {$FORCE_ARCHIVE} {

    archive_project \
        -force \
        -exclude_run_results \
        $ARCHIVE_FILE

} else {

    archive_project \
        -exclude_run_results \
        $ARCHIVE_FILE
}

################################################################################
# Validate generated archive
################################################################################

if {![file isfile $ARCHIVE_FILE]} {

    log_error "Archive file was not generated"
}

if {[file size $ARCHIVE_FILE] == 0} {

    log_error "Generated archive is empty"
}

set ARCHIVE_SIZE_MB [format %.3f [expr {
    [file size $ARCHIVE_FILE] / 1048576.0
}]]

################################################################################
# Retrieve Git revision when available
################################################################################

set GIT_REVISION "N/A"

if {![catch {

    exec git -C $ROOT_DIR rev-parse HEAD

} git_result]} {

    set GIT_REVISION [string trim $git_result]
}

################################################################################
# Generate delivery manifest
################################################################################

log_info "Writing delivery manifest..."

set manifest_handle [open $MANIFEST_FILE w]

puts $manifest_handle "easy_TPU - Project Delivery"
puts $manifest_handle "========================================"
puts $manifest_handle ""
puts $manifest_handle "Author: Bruno Spies"
puts $manifest_handle "Project: $PROJECT_NAME"
puts $manifest_handle "Vivado version: $VIVADO_VERSION"
puts $manifest_handle "FPGA part: $FPGA_PART"
puts $manifest_handle "Git revision: $GIT_REVISION"

puts $manifest_handle "Created: [clock format [clock seconds] \
    -format {%Y-%m-%d %H:%M:%S}]"

puts $manifest_handle ""
puts $manifest_handle "Synthesis top: TPU_top"
puts $manifest_handle "Simulation top: tb_TPU_top"
puts $manifest_handle "VHDL standard: VHDL-2008"
puts $manifest_handle ""
puts $manifest_handle "Default generics: defined in RTL sources"
puts $manifest_handle "Archive: [file tail $ARCHIVE_FILE]"
puts $manifest_handle "Archive size: $ARCHIVE_SIZE_MB MiB"
puts $manifest_handle ""
puts $manifest_handle "Run results excluded from project archive."
puts $manifest_handle "Experimental results are stored in reports/."
puts $manifest_handle ""
puts $manifest_handle "Compatibility notice:"
puts $manifest_handle "Project generated with Vivado $VIVADO_VERSION."
puts $manifest_handle "Vivado 2019.1 compatibility has not been tested."
puts $manifest_handle "For older versions, recreate the project using:"
puts $manifest_handle "scripts/vivado/create_project.tcl"

close $manifest_handle

################################################################################
# Close project
################################################################################

close_project

################################################################################
# Final summary
################################################################################

puts ""
puts "================================================================"
puts " Archive Summary"
puts "================================================================"
puts ""

log_info "Project         : $PROJECT_NAME"
log_info "FPGA part       : $FPGA_PART"
log_info "Vivado version  : $VIVADO_VERSION"
log_info "Git revision    : $GIT_REVISION"
log_info "Archive size    : $ARCHIVE_SIZE_MB MiB"
log_info "Archive         : $ARCHIVE_FILE"
log_info "Recreation Tcl  : $PROJECT_TCL_FILE"
log_info "Manifest        : $MANIFEST_FILE"

log_warning "Vivado 2019.1 compatibility has not been verified"

puts ""
puts "================================================================"
puts " EASY_TPU PROJECT ARCHIVED SUCCESSFULLY"
puts "================================================================"
puts ""
