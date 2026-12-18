# ===========================================================================
# MMMC setup: one library set per voltage, and the 0.50 V
# library bound to the power domain PD_SLOW (from dws_layer.upf).
#
# Sourced by power_gate_upf.tcl through read_mmmc. It uses the variables
# PATH_LIB_BASE, PATH_BASE and SDC, which are set in that script.
# ===========================================================================


# --- library sets -----------------------------------------------------------
# ASAP7
 create_library_set -name ls_0p7 -timing [list \
     $PATH_LIB_BASE/asap7sc7p5t_AO_SLVT_TT_ccs_211120.lib.gz \
     $PATH_LIB_BASE/asap7sc7p5t_INVBUF_SLVT_TT_ccs_220122.lib.gz \
     $PATH_LIB_BASE/asap7sc7p5t_OA_SLVT_TT_ccs_211120.lib.gz \
     $PATH_LIB_BASE/asap7sc7p5t_SEQ_SLVT_TT_ccs_220123.lib.gz \
     $PATH_LIB_BASE/asap7sc7p5t_SIMPLE_SLVT_TT_ccs_211120.lib.gz ]

# 0.7 V library with the same units (ns/pF) as the low-voltage libraries
#create_library_set -name ls_0p7 -timing [list $PATH_LIB_LV/slvt_tt_0p70v_25c.lib]


# choose between 0p30, 0p35, 0p40, 0p45 and 0p50. 0p50 is the old name, but i kept it for simplicity
create_library_set -name ls_0p5 -timing [list \
    $PATH_LIB_LV/slvt_tt_${LV}v_25c.lib ]

# --- timing conditions (one per voltage) -------------------------------------
create_timing_condition -name tc_0p7 -library_sets ls_0p7
create_timing_condition -name tc_0p5 -library_sets ls_0p5

# --- RC corner --------
create_rc_corner -name rc_typ -temperature 25

# --- delay corner: default 0.7 V, PD_SLOW at 0.5 V ---------------------------
create_delay_corner -name dc_v5 -rc_corner rc_typ \
    -timing_condition {tc_0p7 PD_SLOW@tc_0p5}

# --- constraints and analysis view -------------------------------------------
create_constraint_mode -name cm_func -sdc_files [list $SDC]

create_analysis_view -name av_v5 -constraint_mode cm_func -delay_corner dc_v5
set_analysis_view -setup av_v5 -hold av_v5