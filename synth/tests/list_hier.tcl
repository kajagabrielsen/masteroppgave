# ===========================================================================
# Helper: list the hierarchical instances in the parallel netlist, so the exact
# names can be put into dws_layer.upf.
#
# Run from synth/work:
#   export DESIGN_NAME=dws_layer
#   OUT_SUBDIR=dws_layer_parallel genus -batch -f ../list_hier.tcl -log list_hier.log
# ===========================================================================
set CWD [pwd]
set PATH_BASE "$CWD/.."
source $PATH_BASE/config_syn.tcl

set DESIGN_NAME $::env(DESIGN_NAME)
if {[info exists ::env(OUT_SUBDIR)]} { set OUT_SUBDIR $::env(OUT_SUBDIR) } else { set OUT_SUBDIR $DESIGN_NAME }
set PATH_OUT $PATH_BASE/out/${LIB_VDD}V_${LIB_TEMP}C_${LIB_CORNER}_${TIMING_CLOCK_PERIOD}ps/$OUT_SUBDIR
set NETLIST  "$PATH_OUT/${DESIGN_NAME}.v"

set LIB_FILES {}
lappend LIB_FILES $PATH_LIB_BASE/asap7sc7p5t_AO_SLVT_TT_ccs_211120.lib.gz
lappend LIB_FILES $PATH_LIB_BASE/asap7sc7p5t_INVBUF_SLVT_TT_ccs_220122.lib.gz
lappend LIB_FILES $PATH_LIB_BASE/asap7sc7p5t_OA_SLVT_TT_ccs_211120.lib.gz
lappend LIB_FILES $PATH_LIB_BASE/asap7sc7p5t_SEQ_SLVT_TT_ccs_220123.lib.gz
lappend LIB_FILES $PATH_LIB_BASE/asap7sc7p5t_SIMPLE_SLVT_TT_ccs_211120.lib.gz
set_db / .library $LIB_FILES

read_netlist $NETLIST
init_design

# All hierarchical instances, with their full path (written to a file)
set fh [open hier_list.txt w]
foreach h [get_db hinsts *] {
    puts $fh "[get_db $h .name]   ([get_db $h .module.name])"
}
close $fh
puts "\nHierarchy written to [pwd]/hier_list.txt"

# Short summary of the ones that matter for the slow domain
foreach pat {*line_buffer* *padding* *mac* *clk_gen* *conv_cu*} {
    puts "\n--- $pat ---"
    foreach h [get_db hinsts $pat] { puts "  [get_db $h .name]" }
}

set fh [open input_regs.txt w]
foreach i [get_db insts din*_reg_reg*] { puts $fh [get_db $i .name] }
close $fh
exit