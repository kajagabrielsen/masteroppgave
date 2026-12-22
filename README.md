# Low-Power Hardware for Depthwise Separable Convolution with Run-Time Reconfigurable Kernel Size

VHDL source code for the master's thesis by Kaja N. Gabrielsen, Department of Electronic Systems, NTNU, 2026. Supervisor: Trond Ytterdal.

The code implements a depthwise separable convolution (DSC) layer with a 32×32×8 input and a 32×32×16 output in int8, where the kernel size can be switched between 3×3 and 5×5 at run time. The fixed 3×3 design by Knudsen and Fagtun is used as the starting point.

## Repository structure

| Folder      | Contents                                                                                                    |
|-------------|-------------------------------------------------------------------------------------------------------------|
| `rtl/`      | Synthesizable VHDL for all designs                                                                          |
| `sim/tb/`   | Testbenches for RTL simulation                                                                              |
| `sim/gate/` | Testbenches for gate-level simulation                                                                       |
| `synth/`    | Scripts for synthesis, power and timing analysis (TCL), and power intent for the low-voltage analysis (UPF) |

## Designs

- Fixed 3×3
- Reconfigurable
- Clock gating
- Operand isolation
- Parallel

## Tools

- Simulation: Cadence Xcelium
- Synthesis: Cadence Genus
- Power analysis: Cadence Joules
- Technology: ASAP7 7 nm, 0.7 V, 1 GHz (0.30–0.50 V in the slow clock domain for the low-voltage analysis of the parallel design)

Netlists and reports files are not included. The gate-level testbenches and the power and timing scripts therefore require a netlist synthesized from the RTL.