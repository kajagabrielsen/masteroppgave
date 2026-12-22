# Synthesis, power and timing analysis

Scripts for Cadence Genus and Joules. All scripts are run from `synth/work`, and read the common settings in `config_syn.tcl`.

## Scripts

| File                   | Purpose                                                          |
|------------------------|------------------------------------------------------------------|
| `config_syn.tcl`       | Common settings: libraries, corner and clock period              |
| `synth.tcl`            | Synthesis in Genus, writes the netlist and SDC                   |
| `power_gate.tcl`       | Power analysis in Joules with the VCD from gate-level simulation |
| `power_gate_upf.tcl`   | Power analysis of the parallel design with two voltage domains   |
| `timing_upf.tcl`       | Timing analysis of the parallel design with two voltage domains  |
| `mmmc.tcl`             | Library sets for the two voltage domains                         |
| `dws_layer_<LV>.upf`   | Voltage domains, one file per supply voltage of the slow domain  |

## Low-voltage analysis

In the parallel design, the blocks on the slow clock are placed in the power domain `PD_SLOW`, and the rest in `PD_TOP` at 0.70 V. The supply voltage of `PD_SLOW` is selected with the environment variable `LV` (0p30 to 0p50), which selects the UPF file and the library used for the slow domain.

The run commands and environment variables are described at the top of each script.