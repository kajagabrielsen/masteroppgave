# ===========================================================================
# Power analysis WITH UPF: the parallel netlist + VCD, but the blocks in
# PD_SLOW are computed with one of the 0.30, 0.35, 0.40, 0.45 or 0.50 V libraries and the rest with 0.70 V.
#
# This file uses these files:
#   mmmc.tcl          library sets + PD_SLOW bound to one of the <0.7V libraries
#   dws_layer.upf     power domains and supplies
#
# Run from synth/work: (REMEMBER TO CHANGE KERNEL SIZE, LV AND LOG FILE BEFORE RUNNING)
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
# If the log says that the power intent is not applied, uncomment this:
# apply_power_intent
# (Do NOT run commit_power_intent: that would insert cells into the netlist.)

# --- check: which library does each domain use? -----------------------------
# Writes, for one cell in each domain, the library it is bound to.
# PD_SLOW cells must come from the 0.50 V library, the rest from 0.70 V.
# --- check: which domain and library domain do the blocks belong to? -------
# Errors here are caught, so the power analysis always runs.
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


# --- power with VCD ------------------------------------------------------------
# Estimert klokketre for effektanalysen (Joules), ikke i nettlisten
create_clock_tree -name CT1 \
    -clock_buffers {BUFx4_ASAP7_75t_SL BUFx8_ASAP7_75t_SL} \
    -max_sink_slew 100ps -max_insertion_delay 750ps -force

puts "Reading VCD file..."
read_vcd $VCD_FILE -vcd_scope $VCD_SCOPE

report_power > $POWER_RPT
report_power -by_hierarchy -levels 6 -indent_inst -sort_by none \
    -cols cells flops leakage internal switching total pct_power hier > $POWER_HIER_RPT
report_activity > $ACT_RPT

puts "\nPower report:    $POWER_RPT"
puts "Hier report:     $POWER_HIER_RPT"
puts "Library check:   $CHECK_RPT"
