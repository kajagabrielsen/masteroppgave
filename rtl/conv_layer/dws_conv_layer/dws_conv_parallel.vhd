--parallel
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.conv_package.all;

-- Depthwise + pointwise convolution.
--
-- Two clocks (from clk_gen):
--   clk     : fast domain (clk_fast). Serializer/bias/req in depthwise_conv and all of pointwise_conv.
--   clk_mac : slow domain (clk_slow). The acc_mac units in depthwise_conv.
--   phase   : from clk_gen, used by the serializer in depthwise_conv.
-- din and din_valid belong to the slow domain.

entity dws_conv is
    generic(
        G_IN_CHANNELS   : natural := 8;
        G_OUT_CHANNELS  : natural := 16
    );
    port(
        clk     : in std_logic;     -- fast clock (clk_fast)
        clk_mac : in std_logic;     -- slow clock (clk_slow)
        phase   : in std_logic;
        rst     : in std_logic;

        kernel_mode : in t_kernel_mode;
        din_valid   : in std_logic;
        din         : in t_2D_signed_array(0 to G_IN_CHANNELS - 1)(0 to MAX_KERNEL_SIZE*MAX_KERNEL_SIZE - 1)(C_DIN_WIDTH - 1 downto 0);

        depth_weight  : in t_signed_array(0 to G_IN_CHANNELS*MAX_KERNEL_SIZE*MAX_KERNEL_SIZE - 1)(C_DIN_WIDTH - 1 downto 0);
        point_weight  : in t_2D_signed_array(0 to G_OUT_CHANNELS - 1)(0 to G_IN_CHANNELS - 1)(C_DIN_WIDTH - 1 downto 0);

        depth_bias    : in t_signed_array(0 to G_IN_CHANNELS - 1)(C_DOUT_WIDTH - 1 downto 0);
        point_bias    : in t_signed_array(0 to G_OUT_CHANNELS - 1)(C_DOUT_WIDTH - 1 downto 0);

        depth_scalar  : in t_signed_array(0 to G_IN_CHANNELS - 1)(31 downto 0);
        point_scalar  : in t_signed_array(0 to G_OUT_CHANNELS - 1)(31 downto 0);

        dout_valid  : out std_logic;
        dout        : out t_signed_array(0 to G_OUT_CHANNELS - 1)(C_DIN_WIDTH - 1 downto 0)
    );

end entity dws_conv;

architecture structural of dws_conv is

    signal dw_valid : std_logic;
    signal dw_dout  : t_signed_array(0 to G_IN_CHANNELS - 1)(C_DIN_WIDTH - 1 downto 0);

begin

    depthwise_conv : entity work.depthwise_conv(rtl)
                    generic map(
                        G_CHANNELS    => G_IN_CHANNELS
                    )
                    port map(
                        clk         => clk,
                        clk_mac     => clk_mac,
                        phase       => phase,
                        rst         => rst,

                        kernel_mode => kernel_mode,
                        din_valid   => din_valid,
                        din         => din,

                        weight      => depth_weight,
                        bias        => depth_bias,
                        scalar      => depth_scalar,

                        dout_valid  => dw_valid,
                        dout        => dw_dout
                    );

    pointwise_conv : entity work.pointwise_conv(rtl)
                     generic map(
                         G_IN_CHANNELS => G_IN_CHANNELS,
                         G_OUT_CHANNELS => G_OUT_CHANNELS
                     )
                     port map(
                         clk         => clk,
                         rst         => rst,

                         din_valid   => dw_valid,
                         din         => dw_dout,

                         weight      => point_weight,
                         bias        => point_bias,
                         scalar      => point_scalar,

                         dout_valid  => dout_valid,
                         dout        => dout
                     );


end architecture structural;