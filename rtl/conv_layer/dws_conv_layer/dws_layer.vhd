--mode-aware clock gating
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.conv_package.all;


-- the original reconfigurable layer with mode aware clock gating.
-- One clock for everything, 3x3 mode uses the centre 3x3 of the 5x5 hardware,
-- one window per cycle (no parallel windows, no clk_gen, no deserializer).
entity dws_layer is
    generic(
        G_IN_ROW_SIZE   : natural := 32;
        G_OUT_ROW_SIZE  : natural := 32;
        G_IN_CHANNELS   : natural := 8;
        G_OUT_CHANNELS  : natural := 16
    );
    port(
        rst               : in std_logic;
        clk               : in std_logic;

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

    --INPUT REGISTER
    signal din_valid_reg    : std_logic;
    signal din_reg          : t_signed_array(0 to G_IN_CHANNELS - 1)(C_DIN_WIDTH - 1 downto 0); 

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
    attribute keep of din_reg : signal is true;

begin

    p_out : process(clk) is
    begin
        if rising_edge(clk) then
            if rst = '1' then
                dout            <= (others => (others => '0'));
                din_reg         <= (others => (others => '0'));
                din_valid_reg   <= '0';
            else
                dout            <= dout_conv;
                din_reg         <= din;
                din_valid_reg   <= din_valid;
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
            clk             => clk,
            din_valid       => din_valid,
            din_sof         => din_sof,
            din_eof         => din_eof,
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
            clk             => clk,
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
    
    --Create line buffer for each filter
    gen_lb: for in_ch in 0 to G_IN_CHANNELS - 1 generate

        padding : entity work.padding(rtl)
            port map(
                clk         => clk,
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
                clk         => clk,
                rst         => rst,
                kernel_mode => kernel_mode,
                shift_en    => shift_en,
                din_valid   => din_valid_reg,
                din         => din_reg(in_ch),
                dout        => dout_line_buffer(in_ch)
            );   
    end generate;

end architecture structural;