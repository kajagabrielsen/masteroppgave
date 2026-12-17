library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;
use work.conv_package.all;

-- Self-checking testbench for csa_split.
--
-- What it tests:
--   * 5x5: dout0 = sum of all 25 inputs
--   * 3x3: dout0 = sum of inputs 0..8 (window A), dout1 = sum of inputs 9..17 (window B)
--   * latency: 4 cycles in 3x3, 6 cycles in 5x5 (from the edge where din is sampled)
--   * directed extreme values (where the old csa tree failed)
--   * random values, random gaps in din_valid, random din_valid_b in 3x3
--   * dout1_valid is never high in 5x5
--   * mode switching 5x5 -> 3x3 -> 5x5 (pipeline drained between)
--   * no missing and no extra results
--
-- Expected values are computed with ordinary integer arithmetic.
-- Inputs are driven on the falling edge, outputs checked on the falling edge.
-- Requires VHDL-2008.

entity tb_csa_split is
end entity tb_csa_split;

architecture sim of tb_csa_split is
  constant CLK_PERIOD : time    := 10 ns;
  constant PW         : natural := C_DIN_WIDTH + C_WEIGHT_WIDTH;  -- 16
  constant DW         : natural := C_DOUT_WIDTH;                   -- 20
  constant LAT_3X3    : natural := 4;
  constant LAT_5X5    : natural := 6;
  constant N_RANDOM   : natural := 2000;   -- random vectors per mode

  signal clk         : std_logic := '0';
  signal rst         : std_logic := '1';
  signal mode_3x3    : std_logic := '0';
  signal din_valid   : std_logic := '0';
  signal din_valid_b : std_logic := '0';
  signal din         : t_signed_array(0 to 24)(PW - 1 downto 0) := (others => (others => '0'));
  signal dout0_valid : std_logic;
  signal dout0       : signed(DW - 1 downto 0);
  signal dout1_valid : std_logic;
  signal dout1       : signed(DW - 1 downto 0);

  signal sim_done    : boolean := false;
begin

  clk <= not clk after CLK_PERIOD / 2 when not sim_done;

  dut : entity work.csa_split(rtl)
    generic map(
      G_DIN_WIDTH  => PW,
      G_DOUT_WIDTH => DW
    )
    port map(
      clk         => clk,
      rst         => rst,
      mode_3x3    => mode_3x3,
      din_valid   => din_valid,
      din_valid_b => din_valid_b,
      din         => din,
      dout0_valid => dout0_valid,
      dout0       => dout0,
      dout1_valid => dout1_valid,
      dout1       => dout1
    );

  stim : process
    type t_int25    is array (0 to 24) of integer;
    type t_int_fifo is array (0 to 16383) of integer;

    -- Expected results (FIFOs). *_cyc = cycle where the input was sampled.
    variable fa, fa_cyc, fb, fb_cyc : t_int_fifo;
    variable wa, ra, wb, rb         : natural := 0;

    variable cyc      : natural := 0;       -- number of rising edges so far
    variable m3       : boolean := false;   -- current mode, mirrors mode_3x3
    variable errors   : natural := 0;
    variable n_a, n_b : natural := 0;       -- number of checked results
    variable s1       : positive := 42;
    variable s2       : positive := 7;
    variable v        : t_int25;

    -- Random integer in [lo, hi]
    impure function rnd(lo, hi : integer) return integer is
      variable x : real;
      variable r : integer;
    begin
      uniform(s1, s2, x);
      r := lo + integer(floor(x * real(hi - lo + 1)));
      if r > hi then r := hi; end if;
      return r;
    end function;

    -- Random product of two int8 values
    impure function rnd_product return integer is
    begin
      return rnd(-128, 127) * rnd(-128, 127);
    end function;

    procedure fail(msg : string) is
    begin
      report msg severity error;
      errors := errors + 1;
    end procedure;

    -- Check the outputs produced by the rising edge that just happened
    procedure check_outputs is
      variable lat, exp_lat : integer;
    begin
      if m3 then exp_lat := LAT_3X3; else exp_lat := LAT_5X5; end if;

      if dout0_valid = '1' then
        if ra = wa then
          fail("dout0_valid high, but no result was expected (cycle " & integer'image(cyc) & ")");
        else
          if to_integer(dout0) /= fa(ra mod 16384) then
            fail("dout0 wrong: got " & integer'image(to_integer(dout0)) &
                 ", expected " & integer'image(fa(ra mod 16384)) &
                 " (cycle " & integer'image(cyc) & ")");
          end if;
          lat := cyc - fa_cyc(ra mod 16384);
          if lat /= exp_lat then
            fail("dout0 latency " & integer'image(lat) & ", expected " & integer'image(exp_lat));
          end if;
          ra  := ra + 1;
          n_a := n_a + 1;
        end if;
      end if;

      if dout1_valid = '1' then
        if not m3 then
          fail("dout1_valid high in 5x5 mode (cycle " & integer'image(cyc) & ")");
        elsif rb = wb then
          fail("dout1_valid high, but no result was expected (cycle " & integer'image(cyc) & ")");
        else
          if to_integer(dout1) /= fb(rb mod 16384) then
            fail("dout1 wrong: got " & integer'image(to_integer(dout1)) &
                 ", expected " & integer'image(fb(rb mod 16384)) &
                 " (cycle " & integer'image(cyc) & ")");
          end if;
          lat := cyc - fb_cyc(rb mod 16384);
          if lat /= LAT_3X3 then
            fail("dout1 latency " & integer'image(lat) & ", expected " & integer'image(LAT_3X3));
          end if;
          rb  := rb + 1;
          n_b := n_b + 1;
        end if;
      end if;
    end procedure;

    -- Wait one clock cycle (to the falling edge) and check the outputs
    procedure tick is
    begin
      wait until falling_edge(clk);
      cyc := cyc + 1;
      check_outputs;
    end procedure;

    -- Drive one input vector (sampled at the next rising edge) and store expected results
    procedure drive(valid, valid_b : std_logic; vals : t_int25) is
      variable sa, sb, s5 : integer := 0;
    begin
      for i in 0 to 24 loop
        din(i) <= to_signed(vals(i), PW);
      end loop;
      din_valid   <= valid;
      din_valid_b <= valid_b;

      if valid = '1' then
        for i in 0 to 8   loop sa := sa + vals(i); end loop;
        for i in 9 to 17  loop sb := sb + vals(i); end loop;
        s5 := sa + sb;
        for i in 18 to 24 loop s5 := s5 + vals(i); end loop;

        if m3 then fa(wa mod 16384) := sa; else fa(wa mod 16384) := s5; end if;
        fa_cyc(wa mod 16384) := cyc + 1;
        wa := wa + 1;

        if m3 and valid_b = '1' then
          fb(wb mod 16384)     := sb;
          fb_cyc(wb mod 16384) := cyc + 1;
          wb := wb + 1;
        end if;
      end if;
    end procedure;

    procedure idle(n : natural) is
    begin
      for k in 1 to n loop
        tick;
        drive('0', '0', (others => 0));
      end loop;
    end procedure;

    procedure set_mode(three : boolean) is
    begin
      idle(12);                                   -- drain the pipeline first
      m3 := three;
      if three then mode_3x3 <= '1'; else mode_3x3 <= '0'; end if;
      idle(2);
    end procedure;

    -- Directed extreme vectors, then random vectors
    procedure run_vectors(n_rand : natural) is
    begin
      -- all = -128 * -128 (largest product)
      tick; drive('1', '1', (others => 16384));
      -- all = -128 * 127 (most negative product)
      tick; drive('1', '1', (others => -16256));
      -- alternating largest / most negative
      for i in 0 to 24 loop
        if i mod 2 = 0 then v(i) := 16384; else v(i) := -16256; end if;
      end loop;
      tick; drive('1', '1', v);
      -- all zero
      tick; drive('1', '1', (others => 0));
      -- only the last input of each group non-zero
      v := (others => 0); v(8) := 16384; v(17) := -16256; v(24) := 16384;
      tick; drive('1', '1', v);

      -- random, with random gaps in valid and random valid_b
      for n in 1 to n_rand loop
        for i in 0 to 24 loop v(i) := rnd_product; end loop;
        tick;
        if rnd(0, 9) < 8 then                 -- 80 % valid
          if rnd(0, 9) < 8 then
            drive('1', '1', v);
          else
            drive('1', '0', v);               -- window B not valid
          end if;
        else
          drive('0', '0', v);                 -- gap: random data, not valid
        end if;
      end loop;
    end procedure;

  begin
    -- Reset
    rst <= '1';
    idle(5);
    rst <= '0';

    report "Phase 1: 5x5";
    set_mode(false);
    run_vectors(N_RANDOM);

    report "Phase 2: 3x3";
    set_mode(true);
    run_vectors(N_RANDOM);

    report "Phase 3: back to 5x5";
    set_mode(false);
    run_vectors(200);

    idle(12);

    -- All expected results must have come out
    if ra /= wa then
      fail("missing dout0 results: " & integer'image(wa - ra));
    end if;
    if rb /= wb then
      fail("missing dout1 results: " & integer'image(wb - rb));
    end if;

    report "Checked " & integer'image(n_a) & " dout0 results and " &
           integer'image(n_b) & " dout1 results";
    if errors = 0 then
      report "TEST PASSED" severity note;
    else
      report "TEST FAILED with " & integer'image(errors) & " errors" severity failure;
    end if;

    sim_done <= true;
    wait;
  end process;

end architecture sim;