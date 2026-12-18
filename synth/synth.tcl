set CWD [pwd]
set PATH_BASE "$CWD/.."

source $PATH_BASE/config_syn.tcl

set DESIGN_NAME $::env(DESIGN_NAME)
set KERNEL_SIZE $::env(KERNEL_SIZE)

set VCD_SCOPE "tb_${DESIGN_NAME}_${KERNEL_SIZE}/dut"
set VCD_FILE "$PATH_BASE/../sim/vcd_work/work_${DESIGN_NAME}_${KERNEL_SIZE}/${DESIGN_NAME}_${KERNEL_SIZE}.vcd"

# Setup logging
set_db -quiet / .information_level $GENERIC_INFORMATION_LEVEL
set_db -quiet [get_db messages *] .max_print 10
set_db -quiet / .verification_directory_naming_style fv/%s
if {$SUPER_THREAD_DEBUG} {
  set_db -quiet / .super_thread_debug_directory st_debug
}

# Set paths
set PATH_LIB "$PATH_LIB_BASE"
if {[string match "/*" $PATH_SRC_BASE]} {
    set PATH_SRC "$PATH_SRC_BASE"
} else {
    set PATH_SRC "$PATH_BASE/$PATH_SRC_BASE"
}
if {![string match "/*" $FILE_SOURCE_LIST]} {
    set FILE_SOURCE_LIST "$PATH_BASE/$FILE_SOURCE_LIST"
}
set PATH_TECHNOKIT "/eda/kits/asap/asap7/asap7sc7p5t_28/"
set PATH_TECH_LEF "${PATH_TECHNOKIT}/techlef_misc"
set PATH_LEF "${PATH_TECHNOKIT}/LEF"
set PATH_OUT $PATH_BASE/out/${LIB_VDD}V_${LIB_TEMP}C_${LIB_CORNER}_${TIMING_CLOCK_PERIOD}ps/$DESIGN_NAME
set PATH_REPORTS $PATH_BASE/synthesis_reports/${LIB_VDD}V_${LIB_TEMP}C_${LIB_CORNER}_${TIMING_CLOCK_PERIOD}ps/$DESIGN_NAME

set REPORT_DIR "$PATH_BASE/vcd_reports/${DESIGN_NAME}_${KERNEL_SIZE}"
file mkdir $REPORT_DIR
set RUN_TAG [clock format [clock seconds] -format "%Y%m%d_%H%M%S"]
set POWER_RPT "${REPORT_DIR}/power_vcd_average_${RUN_TAG}.rpt"
set ACT_RPT   "${REPORT_DIR}/activity_${RUN_TAG}.rpt"

puts "=========================================="
puts "SYNTH + POWER ANALYSIS SETUP"
puts "=========================================="
puts "DESIGN_NAME  = $DESIGN_NAME"
puts "KERNEL_SIZE  = $KERNEL_SIZE"
puts "VCD_FILE     = $VCD_FILE"
puts "POWER_RPT    = $POWER_RPT"
puts "ACTIVITY_RPT = $ACT_RPT"
puts "=========================================="

# Setup super threading
set_db / .auto_partition true
set_db / .max_super_thread_cache_size $SUPER_THREAD_CACHE_SIZE
set_db / .max_cpus_per_server $SUPER_THREAD_SERVERS

# Create list of LIB files
set LIB_FILES {}
lappend LIB_FILES $PATH_LIB/asap7sc7p5t_AO_SLVT_TT_ccs_211120.lib.gz
lappend LIB_FILES $PATH_LIB/asap7sc7p5t_INVBUF_SLVT_TT_ccs_220122.lib.gz
lappend LIB_FILES $PATH_LIB/asap7sc7p5t_OA_SLVT_TT_ccs_211120.lib.gz
lappend LIB_FILES $PATH_LIB/asap7sc7p5t_SEQ_SLVT_TT_ccs_220123.lib.gz
lappend LIB_FILES $PATH_LIB/asap7sc7p5t_SIMPLE_SLVT_TT_ccs_211120.lib.gz

# Create list of LEF files
set LEF_FILES {}
lappend LEF_FILES $PATH_TECH_LEF/asap7_tech_4x_201209.lef
lappend LEF_FILES $PATH_LEF/asap7sc7p5t_28_SL_1x_220121a.lef

# Setup design libraries
set_db / .library $LIB_FILES
set_db / .lef_library $LEF_FILES

# Netlist naming settings
set_db / .hdl_use_if_generate_prefix $NAMING_USE_IF_GENERATE_PREFIX
set_db / .hdl_use_for_generate_prefix $NAMING_USE_FOR_GENERATE_PREFIX
set_db / .hdl_array_naming_style %s_%d_
set_db / .hdl_generate_separator "___"
set_db / .hdl_generate_index_style %s_G_%d_
set_db / .hdl_interface_separator "__"
set_db / .hdl_vhdl_read_version 2008

# Other elaboration settings
set_db / .hdl_track_filename_row_col $GENERIC_TRACK_FILENAMES
set_db / .hdl_max_loop_limit $GENERIC_HDL_LOOP_LIMIT

# Clock gating
if {$CLOCK_GATING_ENABLE} {
  set_db / .lp_insert_clock_gating true
}

# Read source files
set fh [open $FILE_SOURCE_LIST r]
while {[gets ${fh} line]>=0} {
  if {[string match "#*" $line]} {
    # Comment
  } elseif {[string match "*.vhdl" $line] || [string match "*.vhd" $line]} {
    read_hdl -vhdl $PATH_SRC/$line
  } elseif {[string match "*.v" $line]} {
    read_hdl $PATH_SRC/$line
  } elseif {[string match "*.sv" $line]} {
    read_hdl -sv $PATH_SRC/$line
  } else {
    puts "\nSCRIPT  : Invalid file type: $line.\n"
  }
}
close ${fh}

# Elaborate

puts "\nSCRIPT  : Starting elaboration at: [clock format [clock seconds] -format {%x %X}].\n"
elaborate $DESIGN_NAME
puts "\nSCRIPT  : Elaboration finished at: [clock format [clock seconds] -format {%x %X}]."

# The fast-clock ICG has a constant enable ('1') and must not be removed
set_db [get_db insts *u_icg_fast*] .preserve true
set_db [get_db insts *u_icg_slow*] .preserve true
puts "ICG cells: [get_db insts *u_icg*]"

file mkdir $PATH_OUT

# Synthesis settings
set_db / .auto_ungroup $SYNTH_AUTO_UNGROUP

# Setup timing
create_clock -name $TIMING_CLOCK_PORT -period $TIMING_CLOCK_PERIOD [get_ports $TIMING_CLOCK_PORT]
set_input_delay -clock [get_clocks $TIMING_CLOCK_PORT] -name InputDelay $TIMING_INPUT_DELAY [get_ports -filter "direction==in && name != clk"]
set_output_delay -clock [get_clocks $TIMING_CLOCK_PORT] -name OutputDelay $TIMING_OUTPUT_DELAY [get_ports -filter "direction==out"]

# Retiming
if {$RETIMING_ENABLE} {
  set_db [get_design design:*] .retime true
  foreach e $RETIMING_DONT_RETIME {
    set_db [get_db insts $e*] .dont_retime true
  }
}

# Set multi cycle paths
foreach l $MULTI_CYCLE_PATHS {
  set_multicycle_path -setup -from [get_db insts *[lindex $l 0]*] -to [get_db insts *[lindex $l 1]*] [lindex $l 2]
  set_multicycle_path -hold -from [get_db insts *[lindex $l 0]*] -to [get_db insts *[lindex $l 1]*] [expr [lindex $l 2] - 1]
}

# Set cells to avoid
foreach l $CELLS_AVOID {
  set_db [get_lib_cells $l] .avoid true
}

# Synthesis settings
set_db / .syn_generic_effort $SYNTH_GENERIC_EFFORT
set_db / .syn_map_effort $SYNTH_MAP_EFFORT
set_db / .syn_opt_effort $SYNTH_OPT_EFFORT
if {$PHYSICAL_ENABLE} {
  set_db / .phys_checkout_innovus_license true
  set_db / .phys_flow_effort $PHYSICAL_EFFORT
  set_db [get_db designs] .utilization_threshold $PHYSICAL_UTILIZATION
  read_def -keep_all_instances $PATH_BASE/synthesis/$DESIGN_NAME/fp/${DESIGN_NAME}_fp.def
}

# Synthesis
puts "\nSCRIPT  : Starting generic synthesis at: [clock format [clock seconds] -format {%x %X}].\n"
if {$PHYSICAL_ENABLE} {
  syn_generic -physical
} else {
  syn_generic
}
puts "\nSCRIPT  : Generic synthesis finished at: [clock format [clock seconds] -format {%x %X}]."

puts "\nSCRIPT  : Starting synthesis top mapped at: [clock format [clock seconds] -format {%x %X}].\n"
if {$PHYSICAL_ENABLE} {
  syn_map -physical
} else {
  syn_map
}
puts "\nSCRIPT  : Synthesis to mapped finished at: [clock format [clock seconds] -format {%x %X}]."

puts "\nSCRIPT  : Starting gate level optimization at: [clock format [clock seconds] -format {%x %X}].\n"
if {$PHYSICAL_ENABLE} {
  syn_opt -physical
} else {
  syn_opt
}
puts "\nSCRIPT  : Gate level optimization finished at: [clock format [clock seconds] -format {%x %X}]."

file mkdir $PATH_OUT
file mkdir $PATH_REPORTS
write_hdl -pg > $PATH_OUT/${DESIGN_NAME}.v
write_sdc > $PATH_OUT/${DESIGN_NAME}.sdc.gz
report_area                > $PATH_REPORTS/area.txt
report_timing              > $PATH_REPORTS/timing.txt
report_qor                 > $PATH_REPORTS/qor.txt
report_gates               > $PATH_REPORTS/gates.txt
report_clock_gating        > $PATH_REPORTS/clock_gating.txt
report_clocks              > $PATH_REPORTS/clocks.txt
check_timing_intent        > $PATH_REPORTS/timing_intent.txt


exit