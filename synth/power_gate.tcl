# ===========================================================================
# Power analysis based on the VCD from the gate-level simulation.
#
# Run from synth/work after synth.tcl has written the netlist and SDC, and
# run_gate_sim.sh has written the gate-level VCD:
#
#   export DESIGN_NAME=dws_layer
#   export KERNEL_SIZE=3x3        (3x3 or 5x5)
#   genus -lic_startup_options Joules_XL -batch -f ../power_gate.tcl -log power_gate.log
#
# The environment variable LIBSET selects the library set: tt (default, the
# ASAP7 TT libraries at 0.70 V), 0p7lv or 0p5 (the 0.70 V or 0.50 V TT library
# from the low-voltage set, used for the whole design).
# ===========================================================================

set CWD [pwd]
set PATH_BASE "$CWD/.."
source $PATH_BASE/config_syn.tcl

set DESIGN_NAME $::env(DESIGN_NAME)
set KERNEL_SIZE $::env(KERNEL_SIZE)
if {[info exists ::env(LIBSET)]} { set LIBSET $::env(LIBSET) } else { set LIBSET tt }

set PATH_LIB "$PATH_LIB_BASE"
set PATH_OUT $PATH_BASE/out/${LIB_VDD}V_${LIB_TEMP}C_${LIB_CORNER}_${TIMING_CLOCK_PERIOD}ps/$DESIGN_NAME
set NETLIST  "$PATH_OUT/${DESIGN_NAME}.v"
set SDC_GZ   "$PATH_OUT/${DESIGN_NAME}.sdc.gz"
set SDC      "$PATH_OUT/${DESIGN_NAME}.sdc"

set VCD_FILE  "$PATH_BASE/../sim/vcd_work/work_${DESIGN_NAME}_${KERNEL_SIZE}_gate/${DESIGN_NAME}_${KERNEL_SIZE}_gate.vcd"
set VCD_SCOPE "tb_${DESIGN_NAME}_${KERNEL_SIZE}/dut/u_bus/u_dut"

set REPORT_DIR "$PATH_BASE/vcd_reports/${DESIGN_NAME}_${KERNEL_SIZE}_gate"
file mkdir $REPORT_DIR
set RUN_TAG   "${LIBSET}_[clock format [clock seconds] -format "%Y%m%d_%H%M%S"]"
set POWER_RPT "${REPORT_DIR}/power_vcd_average_${RUN_TAG}.rpt"
set ACT_RPT   "${REPORT_DIR}/activity_${RUN_TAG}.rpt"
set POWER_HIER_RPT "${REPORT_DIR}/power_hier_${RUN_TAG}.rpt"

puts "LIBSET    = $LIBSET"
puts "NETLIST   = $NETLIST"
puts "VCD_FILE  = $VCD_FILE"
puts "VCD_SCOPE = $VCD_SCOPE"

if {$LIBSET eq "0p5"} {
    set LIB_FILES [list $PATH_BASE/../lib/slvt_tt_0p50v_25c.lib]
} elseif {$LIBSET eq "0p7lv"} {
    set LIB_FILES [list $PATH_LIB_LV/slvt_tt_0p70v_25c.lib]
} else {
    set LIB_FILES {}
    lappend LIB_FILES $PATH_LIB/asap7sc7p5t_AO_SLVT_TT_ccs_211120.lib.gz
    lappend LIB_FILES $PATH_LIB/asap7sc7p5t_INVBUF_SLVT_TT_ccs_220122.lib.gz
    lappend LIB_FILES $PATH_LIB/asap7sc7p5t_OA_SLVT_TT_ccs_211120.lib.gz
    lappend LIB_FILES $PATH_LIB/asap7sc7p5t_SEQ_SLVT_TT_ccs_220123.lib.gz
    lappend LIB_FILES $PATH_LIB/asap7sc7p5t_SIMPLE_SLVT_TT_ccs_211120.lib.gz
}

foreach f [concat $LIB_FILES [list $NETLIST $SDC_GZ $VCD_FILE]] {
  if {![file exists $f]} { puts "ERROR: Missing file: $f"; exit 1 }
}

set_db / .library $LIB_FILES

set PATH_TECHNOKIT "/eda/kits/asap/asap7/asap7sc7p5t_28"
set LEF_FILES {}
lappend LEF_FILES $PATH_TECHNOKIT/techlef_misc/asap7_tech_4x_201209.lef
lappend LEF_FILES $PATH_TECHNOKIT/LEF/asap7sc7p5t_28_SL_1x_220121a.lef
set_db / .lef_library $LEF_FILES

read_netlist $NETLIST
exec gunzip -kf $SDC_GZ
read_sdc $SDC
init_design

# --- Estimated clock tree for the power analysis (not in the netlist) ---
create_clock_tree -name CT1 \
    -clock_buffers {BUFx4_ASAP7_75t_SL BUFx8_ASAP7_75t_SL} \
    -max_sink_slew 100ps -max_insertion_delay 750ps -force

puts "Reading VCD file..."
read_vcd $VCD_FILE -vcd_scope $VCD_SCOPE

report_power > $POWER_RPT
report_power -by_hierarchy -levels 6 -indent_inst -sort_by none \
    -cols cells flops leakage internal switching total pct_power hier > $POWER_HIER_RPT

# Clock tree information: buffer count, area and power of the estimated tree
set ct_rpt ${REPORT_DIR}/clock_tree_${RUN_TAG}.rpt
set f [open $ct_rpt w]
puts $f "depth:                  [get_clock_tree_info -ctg_name CT1 -depth]"
puts $f "buffers (all):          [get_clock_tree_info -ctg_name CT1 -buffer_cnt all]"
puts $f "buffers (root):         [get_clock_tree_info -ctg_name CT1 -buffer_cnt root]"
puts $f "buffers (branch):       [get_clock_tree_info -ctg_name CT1 -buffer_cnt branch]"
puts $f "buffers (leaf):         [get_clock_tree_info -ctg_name CT1 -buffer_cnt leaf]"
puts $f "buffer area (all):      [get_clock_tree_info -ctg_name CT1 -buffer_area all]"
puts $f "fanout (avg min max):   [get_clock_tree_info -ctg_name CT1 -fanout all -add_min_max]"
puts $f "tree power (leak int sw tot): [get_clock_tree_info -ctg_name CT1 -power]"
puts $f "buffer power (all):     [get_clock_tree_info -ctg_name CT1 -buffer_power all]"
close $f
report_activity > $ACT_RPT

puts "\nPower report:    $POWER_RPT"
puts "Hier report:     $POWER_HIER_RPT"
puts "Activity report: $ACT_RPT"
exit