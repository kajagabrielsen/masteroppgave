-- ===========================================================================
-- dws_layer_gate: VHDL-wrapper for gate-level-simulering.
--
-- Pakker array-portene fra testbenken inn i flate busser og kobler dem til
-- Verilog-wrapperen dws_layer_km_bus_wrap, som igjen instansierer den
-- syntetiserte netlisten (dws_layer.v). Netlistens portnavn (din_0_,
-- point_weight_13__4_ ...) er ikke lovlige VHDL-navn, derfor mellomleddet
-- i Verilog.
--
-- Hierarki: dut (denne) -> u_bus (Verilog-wrapper) -> u_dut (netlisten)
-- VARIANT 1 (plain 3x3 design, not reconfigurable):
--   * The netlist has no kernel_mode port. The kernel_mode input below is
--     kept only so that the gate testbenches can be used unchanged; it is
--     not connected.
--   * The netlist has 9 depthwise weights per channel (72 in total). This
--     wrapper takes the same 200 weights (8 x 5x5) as the other variants and
--     passes on the centre 3x3 of each kernel, index ch*25 + (r+1)*5 + (c+1).
--     These are exactly the weights the reconfigurable designs use in 3x3
--     mode (and the same as stim_depth_weight_3x3 in tb_stim_pkg).
-- ===========================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.conv_package.all;

entity dws_layer_gate is
    port(
        rst          : in  std_logic;
        clk          : in  std_logic;
        kernel_mode  : in  t_kernel_mode;
        din_sof      : in  std_logic;
        din_eof      : in  std_logic;
        din_valid    : in  std_logic;
        din          : in  t_signed_array(0 to 7)(7 downto 0);
        depth_weight : in  t_signed_array(0 to 199)(7 downto 0);
        depth_bias   : in  t_signed_array(0 to 7)(19 downto 0);
        depth_scalar : in  t_signed_array(0 to 7)(31 downto 0);
        point_weight : in  t_2D_signed_array(0 to 15)(0 to 7)(7 downto 0);
        point_bias   : in  t_signed_array(0 to 15)(19 downto 0);
        point_scalar : in  t_signed_array(0 to 15)(31 downto 0);
        dout_sof     : out std_logic;
        dout_eof     : out std_logic;
        dout_valid   : out std_logic;
        dout         : out t_signed_array(0 to 15)(7 downto 0)
    );
end entity dws_layer_gate;

architecture wrap of dws_layer_gate is

    component dws_layer_km_bus_wrap is
        port(
            rst          : in  std_logic;
            clk          : in  std_logic;
            din_sof      : in  std_logic;
            din_eof      : in  std_logic;
            din_valid    : in  std_logic;
            din          : in  std_logic_vector(63 downto 0);
            depth_weight : in  std_logic_vector(575 downto 0);
            depth_bias   : in  std_logic_vector(159 downto 0);
            depth_scalar : in  std_logic_vector(255 downto 0);
            point_weight : in  std_logic_vector(1023 downto 0);
            point_bias   : in  std_logic_vector(319 downto 0);
            point_scalar : in  std_logic_vector(511 downto 0);
            dout_sof     : out std_logic;
            dout_eof     : out std_logic;
            dout_valid   : out std_logic;
            dout         : out std_logic_vector(127 downto 0)
        );
    end component;

    signal din_bus          : std_logic_vector(63 downto 0);
    signal depth_weight_bus : std_logic_vector(575 downto 0);
    signal depth_bias_bus   : std_logic_vector(159 downto 0);
    signal depth_scalar_bus : std_logic_vector(255 downto 0);
    signal point_weight_bus : std_logic_vector(1023 downto 0);
    signal point_bias_bus   : std_logic_vector(319 downto 0);
    signal point_scalar_bus : std_logic_vector(511 downto 0);
    signal dout_bus         : std_logic_vector(127 downto 0);

begin

    gen_din : for i in 0 to 7 generate
        din_bus(8*i+7 downto 8*i) <= std_logic_vector(din(i));
    end generate;
    -- centre 3x3 of each 5x5 kernel -> weight (ch, r, c) at ch*9 + r*3 + c
    gen_dw_ch : for ch in 0 to 7 generate
        gen_dw_r : for r in 0 to 2 generate
            gen_dw_c : for c in 0 to 2 generate
                depth_weight_bus(8*(ch*9 + r*3 + c)+7 downto 8*(ch*9 + r*3 + c))
                    <= std_logic_vector(depth_weight(ch*25 + (r+1)*5 + (c+1)));
            end generate;
        end generate;
    end generate;
    gen_db : for i in 0 to 7 generate
        depth_bias_bus(20*i+19 downto 20*i) <= std_logic_vector(depth_bias(i));
        depth_scalar_bus(32*i+31 downto 32*i) <= std_logic_vector(depth_scalar(i));
    end generate;
    gen_pw_o : for o in 0 to 15 generate
        gen_pw_i : for i in 0 to 7 generate
            point_weight_bus(8*(o*8+i)+7 downto 8*(o*8+i)) <= std_logic_vector(point_weight(o)(i));
        end generate;
        point_bias_bus(20*o+19 downto 20*o)   <= std_logic_vector(point_bias(o));
        point_scalar_bus(32*o+31 downto 32*o) <= std_logic_vector(point_scalar(o));
        dout(o) <= signed(dout_bus(8*o+7 downto 8*o));
    end generate;

    u_bus : dws_layer_km_bus_wrap
        port map(
            rst          => rst,
            clk          => clk,
            din_sof      => din_sof,
            din_eof      => din_eof,
            din_valid    => din_valid,
            din          => din_bus,
            depth_weight => depth_weight_bus,
            depth_bias   => depth_bias_bus,
            depth_scalar => depth_scalar_bus,
            point_weight => point_weight_bus,
            point_bias   => point_bias_bus,
            point_scalar => point_scalar_bus,
            dout_sof     => dout_sof,
            dout_eof     => dout_eof,
            dout_valid   => dout_valid,
            dout         => dout_bus
        );

end architecture wrap;