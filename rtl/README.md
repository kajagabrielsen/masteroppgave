# RTL

Synthesizable VHDL for the DSC layer.

| Folder / file                 | Contents                                                        |
|-------------------------------|-----------------------------------------------------------------|
| `adder/`                      | Carry-save adder tree (depthwise) and adder tree (pointwise)    |
| `buffers/`                    | Line buffers                                                    |
| `conv_layer/`                 | Control units and clock generator                               |
| `conv_layer/dws_conv_layer/`  | Depthwise, pointwise and top-level layer entities               |
| `deserializer/`               | Input deserializer                                              |
| `mac/`                        | Multiply-accumulate units                                       |
| `packages/`                   | Shared constants and types (`conv_package`)                     |
| `requantization/`             | Requantization of the int32 accumulators to int8                |
| `padding*.vhd`                | Zero padding of the input feature map                           |

`clk_gen.vhd` is used in simulation, while `clk_gen_synth.vhd` uses ASAP7 integrated clock gating cells and is used for synthesis.