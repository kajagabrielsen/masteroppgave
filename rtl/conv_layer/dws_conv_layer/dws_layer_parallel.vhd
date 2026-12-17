library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.conv_package.all;

-- Depthwise-separable convolution layer.
--
-- Clock domains (both clocks come from clk_gen):
--   slow domain (clk_slow): input register, conv_cu control, line buffers,
--                           padding and the acc_mac units.
--                           f in 5x5 mode, f/2 in 3x3 mode.
--   fast domain (clk_fast): deserializer, serializer, bias, ReLU,
--                           requantization, pointwise_conv, conv_cu output
--                           counters and the output register. Always f.
--
-- Interface (the same in both modes, and the same as the original layer):
--   one pixel (all channels) per din_valid, at most one per clk cycle in,
--   one pixel per dout_valid out.
--   In 3x3 mode the deserializer builds pixel pairs for the slow domain, and
--   the serializer in depthwise_conv splits the results again.
--   G_IN_ROW_SIZE must be even.

entity dws_layer is
    generic(
        G_IN_ROW_SIZE   : natural := 32;
        G_OUT_ROW_SIZE  : natural := 32;
        G_IN_CHANNELS   : natural := 8;
        G_OUT_CHANNELS  : natural := 16
    );
    port(
        rst               : in std_logic;
        clk               : in std_logic;    -- input clock, frequency f

        kernel_mode       : in t_kernel_mode := KERNEL_3X3;
        din_sof           : in std_logic;
        din_eof           : in std_logic;
        din_valid         : in std_logic;
        din               : in t_signed_array(0 to G_IN_CHANNELS - 1)(C_DIN_WIDTH - 1 downto 0);
        depth_weight      : in t_signed_array(0 to G_IN_CHANNELS * MAX_KERNEL_SIZE * MAX_KERNEL_SIZE - 1)(C_DIN_WIDTH - 1 downto 0);
        depth_bias        : in t_signed_array(0 to G_IN_CHANNELS - 1)(C_DOUT_WIDTH - 1 downto 0);
        depth_scalar      : in t_signed_array(0 to G_IN_CHANNELS - 1)(31 downto 0);
        point_weight      : in t_2D_signed_array(0 to G_OUT_CHANNELS - 1)(0 to G_IN_CHANNELS - 1)(C_DIN_WIDTH - 1 downto 0);
        point_bias        : in t_signed_array(0 to G_OUT_CHANNELS - 1)(C_DOUT_WIDTH - 1 downto 0);
        point_scalar      : in t_signed_array(0 to G_OUT_CHANNELS - 1)(31 downto 0);

        dout_sof          : out std_logic;
        dout_eof          : out std_logic;
        dout_valid        : out std_logic;
        dout              : out t_signed_array(0 to G_OUT_CHANNELS - 1)(C_DIN_WIDTH - 1 downto 0)
    );
end entity dws_layer;

architecture structural of dws_layer is

    --CLOCKS
    signal clk_fast         : std_logic;
    signal clk_slow         : std_logic;
    signal phase            : std_logic;

    --DESERIALIZER (fast domain)
    signal deser_valid      : std_logic;
    signal deser_sof        : std_logic;
    signal deser_eof        : std_logic;
    signal deser_dout0      : t_signed_array(0 to G_IN_CHANNELS - 1)(C_DIN_WIDTH - 1 downto 0);
    signal deser_dout1      : t_signed_array(0 to G_IN_CHANNELS - 1)(C_DIN_WIDTH - 1 downto 0);

    --INPUT REGISTER (slow domain)
    signal din_valid_reg    : std_logic;
    signal din_reg          : t_signed_array(0 to G_IN_CHANNELS - 1)(C_DIN_WIDTH - 1 downto 0);
    signal din1_reg         : t_signed_array(0 to G_IN_CHANNELS - 1)(C_DIN_WIDTH - 1 downto 0);

    --CONV
    signal dout_conv_valid  : std_logic;
    signal dout_conv        : t_signed_array(0 to G_OUT_CHANNELS - 1)(C_DIN_WIDTH - 1 downto 0);

    --LINE BUFFER
    signal shift_en         : std_logic;
    signal dout_line_buffer : t_2D_signed_array(0 to G_IN_CHANNELS - 1)(0 to MAX_KERNEL_SIZE*MAX_KERNEL_SIZE - 1)(C_DIN_WIDTH - 1 downto 0);

    --PADDING
    signal padding_valid    : std_logic_vector(0 to G_IN_CHANNELS - 1);
    signal pad_sel          : std_logic_vector(0 to MAX_KERNEL_SIZE*MAX_KERNEL_SIZE - 1);
    signal pad_en           : std_logic;
    signal window           : t_2D_signed_array(0 to G_IN_CHANNELS - 1)(0 to MAX_KERNEL_SIZE*MAX_KERNEL_SIZE - 1 )(C_DIN_WIDTH - 1 downto 0);

    attribute keep : boolean;
    attribute keep of din_reg  : signal is true;
    attribute keep of din1_reg : signal is true;

begin

    --CLOCK GENERATION: f/2 for the slow domain in 3x3 mode
    u_clk_gen : entity work.clk_gen(rtl)
        port map(
            clk_in      => clk,
            rst         => rst,
            kernel_mode => kernel_mode,
            clk_fast    => clk_fast,
            clk_slow    => clk_slow,
            phase       => phase
        );

    --DESERIALIZER (fast domain): pixels -> pixel pairs in 3x3 mode
    u_deser : entity work.deserializer(rtl)
        generic map(
            G_CHANNELS  => G_IN_CHANNELS
        )
        port map(
            clk         => clk_fast,
            rst         => rst,
            kernel_mode => kernel_mode,
            phase       => phase,
            din_valid   => din_valid,
            din_sof     => din_sof,
            din_eof     => din_eof,
            din         => din,
            dout_valid  => deser_valid,
            dout_sof    => deser_sof,
            dout_eof    => deser_eof,
            dout0       => deser_dout0,
            dout1       => deser_dout1
        );

    --INPUT REGISTER (slow domain)
    p_in : process(clk_slow) is
    begin
        if rising_edge(clk_slow) then
            if rst = '1' then
                din_reg         <= (others => (others => '0'));
                din1_reg        <= (others => (others => '0'));
                din_valid_reg   <= '0';
            else
                din_reg         <= deser_dout0;
                din1_reg        <= deser_dout1;
                din_valid_reg   <= deser_valid;
            end if;
        end if;
    end process p_in;

    --OUTPUT REGISTER (fast domain)
    p_out : process(clk_fast) is
    begin
        if rising_edge(clk_fast) then
            if rst = '1' then
                dout            <= (others => (others => '0'));
            else
                dout            <= dout_conv;
            end if;
        end if;
    end process p_out;

    cu : entity work.conv_cu(rtl)
        generic map (
            G_IN_ROW_SIZE   => G_IN_ROW_SIZE,
            G_OUT_ROW_SIZE  => G_OUT_ROW_SIZE
        )
        port map (
            rst             => rst,
            clk_mac         => clk_slow,
            clk             => clk_fast,
            kernel_mode     => kernel_mode,
            din_valid       => deser_valid,
            din_sof         => deser_sof,
            din_eof         => deser_eof,
            shift_en        => shift_en,
            pad_en          => pad_en,
            pad_sel         => pad_sel,
            dout_valid      => dout_valid,
            dout_conv_valid => dout_conv_valid,
            dout_sof        => dout_sof,
            dout_eof        => dout_eof
        );


    conv : entity work.dws_conv(structural)
        generic map(
            G_IN_CHANNELS   => G_IN_CHANNELS,
            G_OUT_CHANNELS  => G_OUT_CHANNELS
        )
        port map(
            clk             => clk_fast,
            clk_mac         => clk_slow,
            phase           => phase,
            rst             => rst,
            kernel_mode     => kernel_mode,
            din_valid       => padding_valid(0),
            din             => window,
            depth_weight    => depth_weight,
            point_weight    => point_weight,
            depth_bias      => depth_bias,
            point_bias      => point_bias,
            depth_scalar    => depth_scalar,
            point_scalar    => point_scalar,
            dout_valid      => dout_conv_valid,
            dout            => dout_conv
        );

    --Create line buffer and padding for each input channel (slow domain)
    gen_lb: for in_ch in 0 to G_IN_CHANNELS - 1 generate

        padding : entity work.padding(rtl)
            port map(
                clk         => clk_slow,
                rst         => rst,
                en          => pad_en,
                sel         => pad_sel,
                din         => dout_line_buffer(in_ch),
                dout        => window(in_ch),
                dout_valid  => padding_valid(in_ch)
            );

        line_buffer : entity work.line_buffer(rtl)
            generic map(
                G_ROW_SIZE     => G_IN_ROW_SIZE
            )
            port map (
                clk         => clk_slow,
                rst         => rst,
                kernel_mode => kernel_mode,
                shift_en    => shift_en,
                din_valid   => din_valid_reg,
                din         => din_reg(in_ch),     -- pixel x   of this channel
                din1        => din1_reg(in_ch),    -- pixel x+1 of this channel
                dout        => dout_line_buffer(in_ch)
            );
    end generate;

end architecture structural;