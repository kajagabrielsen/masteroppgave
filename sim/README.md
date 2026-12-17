# Simulation

## RTL testbenches (`tb/`)

| Testbench                | Purpose                           |
|--------------------------|-----------------------------------|
| `tb_stim_pkg.vhd`        | Stimulus and reference model      |
| `tb_dws_layer.vhd`       | Reconfigurable designs            |
| `tb_dws_layer_fixed.vhd` | Fixed 3×3 design                  |
| `tb_acc_mac.vhd`         | Unit test                         |
| `tb_conv_cu.vhd`         | Unit test                         |
| `tb_csa_split.vhd`       | Unit test                         |
| `tb_depthwise_conv.vhd`  | Unit test                         |
| `tb_line_buffer.vhd`     | Unit test                         |

`tb_stim_pkg` uses fixed seeds and is shared by the layer testbenches, both RTL and gate level. In `tb_dws_layer`, the generic `G_TEST` selects 3×3 mode, 5×5 mode or switching between the modes.

## Gate-level testbenches (`gate/`)

| File                               | Purpose                                           |
|------------------------------------|---------------------------------------------------|
| `tb_dws_layer_3x3_gate.vhd`        | Gate-level simulation in 3×3 mode                 |
| `tb_dws_layer_5x5_gate.vhd`        | Gate-level simulation in 5×5 mode                 |
| `dws_layer_gate.vhd`               | Gate-level wrapper for the reconfigurable designs |
| `dws_layer_gate_fixed.vhd`         | Gate-level wrapper for the fixed 3×3 design       |

The gate-level testbenches generate the switching activity used for power analysis in Joules. They require a netlist from Genus, which is not included.