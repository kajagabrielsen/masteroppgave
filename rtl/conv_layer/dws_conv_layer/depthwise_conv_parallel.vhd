--parallel
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.conv_package.all;

--For the depthwise convolution, each input channel has its own set of filter weights
--
-- Two clock domains:
--   clk_mac (slow domain): the acc_mac units.
--            f in 5x5 mode, f/2 in 3x3 mode.
--            In 3x3 mode each acc_mac gives two results per slow cycle (window A and B).
--   clk     (fast domain): serializer, bias, ReLU and requantization. Always f.
--
-- The serializer turns the two results per slow cycle into one result per
-- fast cycle: A in the first fast cycle, B in the second. In 5x5 mode it
-- passes A every cycle. After the serializer everything is as before.
--
-- clk, clk_mac and phase must come from clk_gen (clk = clk_fast).
-- din, din_valid and kernel_mode belong to the slow domain.
-- In 3x3 mode din must hold the 3x4 region (rows 1-3, cols 0-3) for two
-- neighbouring pixels, see acc_mac.

entity depthwise_conv is
    generic(
        G_CHANNELS   : natural := 8
    );

    port(
        clk         : in std_logic;     -- fast clock (clk_fast from clk_gen)
        clk_mac     : in std_logic;     -- slow clock (clk_slow from clk_gen)
        phase       : in std_logic;     -- from clk_gen
        rst         : in std_logic;

        kernel_mode : in t_kernel_mode;
        din_valid   : in std_logic;
        din         : in t_2D_signed_array(0 to G_CHANNELS - 1)(0 to MAX_KERNEL_SIZE*MAX_KERNEL_SIZE - 1)(C_DIN_WIDTH - 1 downto 0);

        weight      : in t_signed_array(0 to G_CHANNELS*MAX_KERNEL_SIZE*MAX_KERNEL_SIZE - 1)(C_DIN_WIDTH - 1 downto 0);
        bias        : in t_signed_array(0 to G_CHANNELS - 1)(C_DOUT_WIDTH - 1 downto 0);
        scalar      : in t_signed_array(0 to G_CHANNELS - 1)(31 downto 0);

        dout_valid  : out std_logic;
        dout        : out t_signed_array(0 to G_CHANNELS - 1)(C_DIN_WIDTH - 1 downto 0)
    );
end entity depthwise_conv;

architecture rtl of depthwise_conv is

    constant C_BIAS_WIDTH : natural := C_DOUT_WIDTH + clog2(G_CHANNELS) + 1;

    signal mode_3x3         : std_logic;

    -- slow domain: acc_mac outputs
    signal mac_valid_a      : std_logic_vector(G_CHANNELS - 1 downto 0);
    signal mac_dout_a       : t_signed_array(0 to G_CHANNELS - 1)(C_DOUT_WIDTH - 1 downto 0);
    signal mac_valid_b      : std_logic_vector(G_CHANNELS - 1 downto 0);
    signal mac_dout_b       : t_signed_array(0 to G_CHANNELS - 1)(C_DOUT_WIDTH - 1 downto 0);

    -- fast domain: serializer output (one result per fast cycle)
    signal ser_valid        : std_logic;
    signal ser_dout         : t_signed_array(0 to G_CHANNELS - 1)(C_DOUT_WIDTH - 1 downto 0);

    signal bias_valid       : std_logic;
    signal bias_dout        : t_signed_array(0 to G_CHANNELS - 1)(C_BIAS_WIDTH - 1 downto 0);

    signal req_din          : t_signed_array(0 to G_CHANNELS - 1)(31 downto 0);
    signal req_din_valid    : std_logic;
    signal req_dout_valid   : std_logic_vector(0 to G_CHANNELS - 1);

begin

    mode_3x3 <= '1' when kernel_mode = KERNEL_3X3 else '0';

    ---------------------------------------------------------------------------
    -- SLOW DOMAIN: one acc_mac per channel
    ---------------------------------------------------------------------------
    gen_mac_units: for i in 0 to G_CHANNELS - 1 generate        --does one convolution for each channel
        mac : entity work.acc_mac(rtl)
            port map(
                clk         => clk_mac,
                rst         => rst,
                kernel_mode => kernel_mode,
                din_valid   => din_valid,
                din_valid_b => '1',             -- only even image widths are used
                din_act     => din(i),
                din_weight  => weight(i*MAX_KERNEL_SIZE*MAX_KERNEL_SIZE to (i+1)*MAX_KERNEL_SIZE*MAX_KERNEL_SIZE - 1),
                dout_valid  => mac_valid_a(i),
                dout        => mac_dout_a(i),   -- window A (3x3) or the 5x5 result
                dout1_valid => mac_valid_b(i),
                dout1       => mac_dout_b(i)    -- window B (3x3 only)
            );
    end generate;

    ---------------------------------------------------------------------------
    -- SERIALIZER (fast domain): 2 results per slow cycle -> 1 per fast cycle
    --
    -- 3x3 mode: the slow registers update on the fast edges where phase = '1'.
    --   phase = '0': first fast cycle after a slow edge  -> take window A
    --   phase = '1': second fast cycle                   -> take window B
    --   (on this edge the slow domain also updates, but the serializer
    --    still samples the old, stable value, as every flip-flop does)
    -- 5x5 mode: clk_mac = clk, so just take A every cycle.
    ---------------------------------------------------------------------------
    p_serialize : process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                ser_valid <= '0';
            else
                if mode_3x3 = '1' and phase = '1' then
                    ser_valid <= mac_valid_b(0);
                    ser_dout  <= mac_dout_b;
                else
                    ser_valid <= mac_valid_a(0);
                    ser_dout  <= mac_dout_a;
                end if;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- FAST DOMAIN: bias, ReLU and requantization (unchanged, but fed by the serializer)
    ---------------------------------------------------------------------------
    p_bias :process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                bias_valid <= '0';
            else
                bias_valid <= ser_valid;
                if ser_valid = '1' then
                    for out_ch in 0 to G_CHANNELS - 1 loop
                        bias_dout(out_ch) <=  resize(ser_dout(out_ch), C_BIAS_WIDTH) + resize(bias(out_ch), C_BIAS_WIDTH);
                    end loop;
                end if;
            end if;
        end if;
    end process;

    p_relu_to_req : process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                req_din_valid <= '0';
            else
                req_din_valid <= bias_valid;
                if bias_valid = '1' then
                    for out_ch in 0 to G_CHANNELS - 1 loop
                        if bias_dout(out_ch) < 0 then
                            req_din(out_ch) <= (others => '0');
                        else
                            req_din(out_ch) <= resize(bias_dout(out_ch), 32);
                        end if;
                    end loop;
                end if;
            end if;
        end if;
    end process;

    gen_req : for i in 0 to G_CHANNELS-1 generate
        requant_inst : entity work.req(rtl)
        generic map (
            G_DIN_WIDTH => 32
        )
            port map(
                clk         => clk,
                rst         => rst,
                din_valid   => req_din_valid,
                din         => req_din(i),
                scalar      => scalar(i),
                dout        => dout(i),
                dout_valid  => req_dout_valid(i)
            );
    end generate gen_req;

    dout_valid <= req_dout_valid(0);

end architecture rtl;