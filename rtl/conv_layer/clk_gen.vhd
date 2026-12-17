library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.conv_package.all;

-- Clock generator for the two clock domains.
--
--   clk_fast : always the full frequency f
--   clk_slow : f in 5x5 mode, f/2 (every second pulse) in 3x3 mode
--   phase    : register on clk_fast that toggles every cycle.
--              In 3x3 mode clk_slow has a pulse on the edges where phase = '1'
--              (value just before the edge). Used by the serializer to know
--              which half of the slow period it is in.
--
-- SIMULATION VERSION (clk_gen_synth.vhd is for synthesis).
-- The clock gate is a latch + AND
--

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
    signal clk_fast_i : std_logic;
    signal clk_slow_i : std_logic;
    signal t          : std_logic := '0';
    signal en_slow    : std_logic;
    signal en_fast_l  : std_logic := '1';
    signal en_slow_l  : std_logic := '1';
begin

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

    -- clock gates: latch is transparent while clk_in is low (as in an ICG)
    process(clk_in, en_slow)
    begin
        if clk_in = '0' then
            en_fast_l <= '1';
            en_slow_l <= en_slow;
        end if;
    end process;

    clk_fast_i <= clk_in and en_fast_l;
    clk_slow_i <= clk_in and en_slow_l;

    -- Both outputs go through exactly the same number of assignments,
    -- so their edges happen in the same simulation delta cycle.
    clk_fast <= clk_fast_i;
    clk_slow <= clk_slow_i;
    phase    <= t;

end architecture rtl;