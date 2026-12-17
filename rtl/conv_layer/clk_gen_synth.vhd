library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.conv_package.all;

-- Clock generator, SYNTHESIS VERSION (ASAP7).
-- Clock gates are real integrated clock gating cells (ICG) from the ASAP7 SLVT library
--
--   clk_fast : clk_in through an ICG with enable fixed to '1'
--   clk_slow : clk_in through an ICG, every pulse in 5x5, every second in 3x3
--   phase    : toggles every fast cycle (used by serializer/deserializer)
--
-- Both clocks go through the same kind of cell, so they are balanced.
-- This also keeps zero-delay gate-level simulation free of races between
-- the two domains. The fast ICG has a constant enable, so Genus has been
-- told not to remove it (preserve / dont_touch on u_icg_fast). (This is set for both fast and slow icg).

entity clk_gen is
    port(
        clk_in      : in  std_logic;
        rst         : in  std_logic;
        kernel_mode : in  t_kernel_mode;
        clk_fast    : out std_logic;
        clk_slow    : out std_logic;
        phase       : out std_logic
    );
end entity clk_gen;

architecture rtl of clk_gen is

    -- ASAP7 integrated clock gating cell (latch_posedge_precontrol)
    --   CLK  : clock in
    --   ENA  : enable (latched while CLK is low)
    --   SE   : scan enable (not used, tied to '0')
    --   GCLK : gated clock out
    component ICGx1_ASAP7_75t_SL is
        port(
            CLK  : in  std_logic;
            ENA  : in  std_logic;
            SE   : in  std_logic;
            GCLK : out std_logic
        );
    end component;

    signal clk_fast_i : std_logic;
    signal t          : std_logic;
    signal en_slow    : std_logic;

begin

    u_icg_fast : ICGx1_ASAP7_75t_SL
        port map(
            CLK  => clk_in,
            ENA  => '1',
            SE   => '0',
            GCLK => clk_fast_i
        );

    u_icg_slow : ICGx1_ASAP7_75t_SL
        port map(
            CLK  => clk_in,
            ENA  => en_slow,
            SE   => '0',
            GCLK => clk_slow
        );

    -- toggle register, one step per fast cycle
    process(clk_fast_i)
    begin
        if rising_edge(clk_fast_i) then
            if rst = '1' then
                t <= '0';
            else
                t <= not t;
            end if;
        end if;
    end process;

    -- slow clock: every pulse in 5x5 (and during reset), every second pulse in 3x3
    en_slow <= '1' when kernel_mode = KERNEL_5X5 or rst = '1' else t;

    clk_fast <= clk_fast_i;
    phase    <= t;

end architecture rtl;