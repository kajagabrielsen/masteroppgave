# ===========================================================================
# Timing of parallel design WITH UPF: PD_SLOW is timed with the 0.30-0.50 V library,
# the rest with 0.70 V (same mmmc.tcl and dws_layer.upf as the power run).
#
#   KERNEL_SIZE=3x3 : kernel_mode = 0, clk_slow = clk/2 on the slow ICG
#   KERNEL_SIZE=5x5 : kernel_mode = 1, the slow domain runs on the full clk
#
# If the worst path in the WHOLE design has positive slack, every path
# meets timing, including the paths inside PD_SLOW and between the domains.
#
# Run from synth/work: (CHANGE KERNEL SIZE, LV AND LOG FILE BEFORE RUNNING)
#   export DESIGN_NAME=dws_layer
#   KERNEL_SIZE=5x5 LV=0p50 OUT_SUBDIR=dws_layer_parallel genus -overwrite -batch \
#       -f ../timing_upf.tcl -log logs/timing_upf_0p50_5x5
# ===========================================================================

set CWD [pwd]
set PATH_BASE "$CWD/.."
source $PATH_BASE/config_syn.tcl

set DESIGN_NAME $::env(DESIGN_NAME)
set KERNEL_SIZE $::env(KERNEL_SIZE)
if {[info exists ::env(LV)]} { set LV $::env(LV) } else { set LV 0p50 }
puts "LV = $LV"
if {[info exists ::env(OUT_SUBDIR)]} { set OUT_SUBDIR $::env(OUT_SUBDIR) } else { set OUT_SUBDIR $DESIGN_NAME }

set PATH_OUT $PATH_BASE/out/${LIB_VDD}V_${LIB_TEMP}C_${LIB_CORNER}_${TIMING_CLOCK_PERIOD}ps/$OUT_SUBDIR
set NETLIST  "$PATH_OUT/${DESIGN_NAME}.v"
set SDC_GZ   "$PATH_OUT/${DESIGN_NAME}.sdc.gz"
set SDC      "$PATH_OUT/${DESIGN_NAME}.sdc"
set UPF      "$PATH_BASE/dws_layer_${LV}.upf"
set MMMC     "$PATH_BASE/mmmc.tcl"

set REPORT_DIR "$PATH_BASE/timing_reports"
file mkdir $REPORT_DIR
set TAG "upf_${LV}_${KERNEL_SIZE}"

puts "KERNEL_SIZE = $KERNEL_SIZE"
puts "NETLIST     = $NETLIST"

foreach f [list $NETLIST $SDC_GZ $UPF $MMMC] {
    if {![file exists $f]} { puts "ERROR: Missing file: $f"; exit 1 }
}
exec gunzip -kf $SDC_GZ

# --- design with two voltage domains ----------------------------------------
read_mmmc $MMMC
read_netlist $NETLIST
read_power_intent -1801 $UPF -module $DESIGN_NAME
init_design

set_interactive_constraint_modes [list cm_func]
#added false paths on the values that never change, so this cannot be the worst path
set_false_path -from [get_ports depth_weight*]
set_false_path -from [get_ports point_weight*]
set_false_path -from [get_ports depth_bias*]
set_false_path -from [get_ports point_bias*]

# --- mode and clocks -----------------------------------------------------------
if {$KERNEL_SIZE eq "3x3"} {
    set_case_analysis 0 [get_ports kernel_mode]
    create_generated_clock -name clk_slow -source [get_ports clk] -divide_by 2 \
        [get_pins u_clk_gen/u_icg_slow/GCLK]
} else {
    # 5x5: the slow ICG passes every clk edge, so the slow domain runs on clk
    set_case_analysis 1 [get_ports kernel_mode]
}

# --- reports ---------------------------------------------------------------------
report_clocks                      > $REPORT_DIR/clocks_${TAG}.rpt
report_timing -max_paths 20        > $REPORT_DIR/all_${TAG}.rpt
check_timing_intent > $REPORT_DIR/lint_${TAG}.rpt
if {$KERNEL_SIZE eq "3x3"} {
    report_timing -group clk_slow -max_paths 5 > $REPORT_DIR/timing_slow_${TAG}.rpt
}

# Worst paths through the MAC units (in PD_SLOW). Wrapped in catch, so a
# naming problem here does not stop the script.
if {[catch {
    report_timing -max_paths 10 \
        -through [get_pins conv/depthwise_conv/gen_mac_units_G_*____mac/*] \
        > $REPORT_DIR/mac_${TAG}.rpt
} err]} { puts "NOTE: MAC report skipped: $err" }

puts "\nReports in $REPORT_DIR (*_${TAG}.rpt)"
exit