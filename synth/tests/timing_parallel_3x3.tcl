# ===========================================================================
# Timing of the PARALLEL design in 3x3 mode, with the slow clock at f/2.
#
# Reads the finished netlist + SDC (no new synthesis), locks the design in
# 3x3 mode and defines clk_slow as a divide-by-2 clock on the output of the
# slow ICG. Then reports the worst paths:
#   slow -> slow  : line buffers, padding, acc_mac   (period 2000 ps)
#   slow -> fast  : acc_mac results into the serializer, etc.
#   fast -> slow  : deserializer into the input register, etc.
#
# Choose the library with the env variable LIBSET:
#   LIBSET=tt    the normal TT libraries (0.70 V, 25 C)        [default]
#   LIBSET=0p5   the 0.50 V TT library (slvt_tt_0p50v_25c.lib)
# The WHOLE design is analysed with the chosen library. With LIBSET=0p5 only
# the paths inside the slow domain are meaningful (the fast domain will stay
# at 0.70 V in the real design).
#
# Run from synth/work:
#   export DESIGN_NAME=dws_layer
#   export OUT_SUBDIR=dws_layer_parallel     (if the netlist is in a saved copy)
#   LIBSET=tt  genus -batch -f timing_parallel_3x3.tcl -log timing_parallel_3x3_tt.log
#   LIBSET=0p5 genus -batch -f timing_parallel_3x3.tcl -log timing_parallel_3x3_0p5.log
# ===========================================================================

set CWD [pwd]
set PATH_BASE "$CWD"
source $PATH_BASE/config_syn.tcl

set DESIGN_NAME $::env(DESIGN_NAME)
if {[info exists ::env(LIBSET)]} { set LIBSET $::env(LIBSET) } else { set LIBSET tt }

# Folder with the netlist under out/<corner>/. Default: the design name.
# Set OUT_SUBDIR to use a saved copy, e.g. OUT_SUBDIR=dws_layer_parallel
if {[info exists ::env(OUT_SUBDIR)]} { set OUT_SUBDIR $::env(OUT_SUBDIR) } else { set OUT_SUBDIR $DESIGN_NAME }
set PATH_OUT $PATH_BASE/out/${LIB_VDD}V_${LIB_TEMP}C_${LIB_CORNER}_${TIMING_CLOCK_PERIOD}ps/$OUT_SUBDIR
puts "NETLIST FOLDER = $PATH_OUT"
set NETLIST  "$PATH_OUT/${DESIGN_NAME}.v"
set SDC_GZ   "$PATH_OUT/${DESIGN_NAME}.sdc.gz"
set SDC      "$PATH_OUT/${DESIGN_NAME}.sdc"

set REPORT_DIR "$PATH_BASE/timing_reports"
file mkdir $REPORT_DIR
set TAG "3x3_${LIBSET}"

# --- libraries -------------------------------------------------------------
if {$LIBSET eq "0p5"} {
    set LIB_FILES [list $PATH_BASE/../lib/slvt_tt_0p50v_25c.lib]
} else {
    set LIB_FILES {}
    lappend LIB_FILES $PATH_LIB_BASE/asap7sc7p5t_AO_SLVT_TT_ccs_211120.lib.gz
    lappend LIB_FILES $PATH_LIB_BASE/asap7sc7p5t_INVBUF_SLVT_TT_ccs_220122.lib.gz
    lappend LIB_FILES $PATH_LIB_BASE/asap7sc7p5t_OA_SLVT_TT_ccs_211120.lib.gz
    lappend LIB_FILES $PATH_LIB_BASE/asap7sc7p5t_SEQ_SLVT_TT_ccs_220123.lib.gz
    lappend LIB_FILES $PATH_LIB_BASE/asap7sc7p5t_SIMPLE_SLVT_TT_ccs_211120.lib.gz
}
foreach f [concat $LIB_FILES [list $NETLIST $SDC_GZ]] {
    if {![file exists $f]} { puts "ERROR: Missing file: $f"; exit 1 }
}
set_db / .library $LIB_FILES

# --- design ----------------------------------------------------------------
read_netlist $NETLIST
exec gunzip -kf $SDC_GZ
read_sdc $SDC

# 3x3 mode: kernel_mode = '0' (KERNEL_3X3)
set_case_analysis 0 [get_ports kernel_mode]

# Slow clock: divide-by-2 of clk, on the output pin of the slow ICG.
# (If Genus cannot find the pin, check the name with:
#    get_db pins *u_icg_slow*GCLK* )
create_generated_clock -name clk_slow -source [get_ports clk] -divide_by 2 \
    [get_pins u_clk_gen/u_icg_slow/GCLK]

# --- reports ---------------------------------------------------------------
report_clocks > $REPORT_DIR/clocks_${TAG}.rpt

set SLOW_REGS [all_registers -clock clk_slow]
set FAST_REGS [all_registers -clock clk]
puts "Registers on clk_slow: [llength $SLOW_REGS]"
puts "Registers on clk     : [llength $FAST_REGS]"

report_timing -from $SLOW_REGS -to $SLOW_REGS -max_paths 10 > $REPORT_DIR/slow2slow_${TAG}.rpt
report_timing -from $SLOW_REGS -to $FAST_REGS -max_paths 10 > $REPORT_DIR/slow2fast_${TAG}.rpt
report_timing -from $FAST_REGS -to $SLOW_REGS -max_paths 10 > $REPORT_DIR/fast2slow_${TAG}.rpt
report_timing -max_paths 10                                 > $REPORT_DIR/all_${TAG}.rpt

puts "\nReports in $REPORT_DIR (*_${TAG}.rpt)"
exit