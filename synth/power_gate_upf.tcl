# ===========================================================================
# Power analysis WITH UPF: the parallel netlist + VCD, but the blocks in
# PD_SLOW are computed with one of the 0.30, 0.35, 0.40, 0.45 or 0.50 V libraries and the rest with 0.70 V.
#
# This file uses these files:
#   mmmc.tcl          library sets + PD_SLOW bound to one of the <0.7V libraries
#   dws_layer.upf     power domains and supplies
#
# Run from synth/work: (CHANGE KERNEL SIZE, LV AND LOG FILE BEFORE RUNNING)
#   export DESIGN_NAME=dws_layer
#   LV=0p50 KERNEL_SIZE=3x3 OUT_SUBDIR=dws_layer_parallel genus -overwrite -lic_startup_options Joules_XL -batch -f ../power_gate_upf.tcl -log logs/power_upf_0p50_3x3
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

set VCD_FILE  "$PATH_BASE/../sim/vcd_work/work_${DESIGN_NAME}_${KERNEL_SIZE}_gate/${DESIGN_NAME}_${KERNEL_SIZE}_gate.vcd"
set VCD_SCOPE "tb_${DESIGN_NAME}_${KERNEL_SIZE}/dut/u_bus/u_dut"

set REPORT_DIR "$PATH_BASE/vcd_reports/${DESIGN_NAME}_${KERNEL_SIZE}_gate"
file mkdir $REPORT_DIR
set RUN_TAG        "upf_${LV}_[clock format [clock seconds] -format "%Y%m%d_%H%M%S"]"
set POWER_RPT      "${REPORT_DIR}/power_vcd_average_${RUN_TAG}.rpt"
set POWER_HIER_RPT "${REPORT_DIR}/power_hier_${RUN_TAG}.rpt"
set ACT_RPT        "${REPORT_DIR}/activity_${RUN_TAG}.rpt"
set CHECK_RPT      "${REPORT_DIR}/lib_check_${RUN_TAG}.rpt"

puts "OUT_SUBDIR = $OUT_SUBDIR"
puts "NETLIST    = $NETLIST"
puts "UPF        = $UPF"
puts "VCD_FILE   = $VCD_FILE"

foreach f [list $NETLIST $SDC_GZ $VCD_FILE $UPF $MMMC $PATH_LIB_LV/slvt_tt_${LV}v_25c.lib] {
    if {![file exists $f]} { puts "ERROR: Missing file: $f"; exit 1 }
}
exec gunzip -kf $SDC_GZ

# --- design setup: MMMC (libraries per domain), netlist and UPF --------------
read_mmmc $MMMC

set PATH_TECHNOKIT "/eda/kits/asap/asap7/asap7sc7p5t_28"
read_physical -lef [list \
    $PATH_TECHNOKIT/techlef_misc/asap7_tech_4x_201209.lef \
    $PATH_TECHNOKIT/LEF/asap7sc7p5t_28_SL_1x_220121a.lef ]

read_netlist $NETLIST
read_power_intent -1801 $UPF -module $DESIGN_NAME
init_design

# --- check: power domain and library domain of the blocks -------------------
# Writes, for one instance of each block, its power domain (from the UPF) and
# library domain (from the MMMC). Blocks in PD_SLOW should use the $LV
# library, the rest 0.70 V. Errors are caught, so the power analysis always runs.
set fh [open $CHECK_RPT w]
foreach pat {*line_buffer* *padding* *gen_mac_units* *pointwise* cu} {
    set h [lindex [get_db hinsts $pat] 0]
    if {$h eq ""} { puts $fh "$pat : not found"; continue }
    puts $fh "[get_db $h .name]"
    foreach attr {power_domain library_domain} {
        if {[catch {get_db $h .$attr} v]} { set v "(attribute not available)" }
        puts $fh "    .$attr = $v"
    }
}
close $fh

# --- power with VCD and an estimated clock tree -----------------------------
# Joules uses one library for all clock buffers, so the tree is built twice:
# once with low-voltage buffers (used for PD_SLOW) and once with 0.7 V
# buffers (used for PD_TOP). The two are combined per block afterwards.
set BUF_LV  [list ls_0p5/slvt_tt_${LV}v_25c/BUFx4_ASAP7_75t_SL ls_0p5/slvt_tt_${LV}v_25c/BUFx8_ASAP7_75t_SL]
set BUF_0P7 [list ls_0p7/asap7sc7p5t_INVBUF_SLVT_TT_ccs_211120/BUFx4_ASAP7_75t_SL ls_0p7/asap7sc7p5t_INVBUF_SLVT_TT_ccs_211120/BUFx8_ASAP7_75t_SL]

foreach {tag bufs} [list ctlv $BUF_LV ct07 $BUF_0P7] {
    catch {delete_clock_tree}
    create_clock_tree -name CT_$tag -clock_buffers $bufs \
        -max_sink_slew 100ps -max_insertion_delay 750ps -force
    read_vcd $VCD_FILE -vcd_scope $VCD_SCOPE
    report_power > ${REPORT_DIR}/power_vcd_average_${RUN_TAG}_${tag}.rpt
    report_power -by_hierarchy -levels 6 -indent_inst -sort_by none \
        -cols cells flops leakage internal switching total pct_power hier \
        > ${REPORT_DIR}/power_hier_${RUN_TAG}_${tag}.rpt
}


report_activity > $ACT_RPT

puts "\nReports:         ${REPORT_DIR}/power_*_${RUN_TAG}_ctlv.rpt and _ct07.rpt"
puts "Library check:   $CHECK_RPT"
exit