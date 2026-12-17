library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;
use work.conv_package.all;

-- Self-checking testbench for depthwise_conv with two clock domains.
--
-- DUT : new depthwise_conv. In 3x3 mode acc_mac runs on clk_slow (f/2) and
--       gets one 3x4 region (two neighbouring windows) per slow cycle.
--       The serializer feeds bias/ReLU/req on clk_fast.
-- REF : the previous depthwise_conv (one clock, one window per fast cycle),
--       here called depthwise_conv_ref. It gets the same two windows one by one,
--       each placed where acc_mac reads window A in 3x3 mode (rows 1-3, cols 0-2).
--
-- Both must produce exactly the same stream of output pixels, in the same order.
-- Phase 1: 3x3 (pairs, with random gaps). Phase 2: 5x5. Phase 3: 3x3 again.
-- Requires VHDL-2008.

entity tb_depthwise_conv is
end entity tb_depthwise_conv;

architecture sim of tb_depthwise_conv is
  constant CLK_PERIOD : time    := 10 ns;
  constant CH         : natural := 8;
  constant NW         : natural := MAX_KERNEL_SIZE * MAX_KERNEL_SIZE;   -- 25
  constant N_PAIRS    : natural := 400;
  constant N_5X5      : natural := 400;

  type t_int_arr is array (natural range <>) of integer;

  signal clk_in, clk_fast, clk_slow, phase : std_logic := '0';
  signal rst         : std_logic := '1';
  signal kernel_mode : t_kernel_mode := KERNEL_3X3;
  signal sim_done    : boolean := false;

  signal weight : t_signed_array(0 to CH*NW - 1)(C_DIN_WIDTH - 1 downto 0) := (others => (others => '0'));
  signal bias   : t_signed_array(0 to CH - 1)(C_DOUT_WIDTH - 1 downto 0)  := (others => (others => '0'));
  signal scalar : t_signed_array(0 to CH - 1)(31 downto 0)                := (others => (others => '0'));

  signal dut_valid, ref_valid : std_logic := '0';
  signal dut_din, ref_din     : t_2D_signed_array(0 to CH - 1)(0 to NW - 1)(C_DIN_WIDTH - 1 downto 0)
                              := (others => (others => (others => '0')));
  signal dut_dout_valid, ref_dout_valid : std_logic;
  signal dut_dout, ref_dout   : t_signed_array(0 to CH - 1)(C_DIN_WIDTH - 1 downto 0);

  signal n_compared : natural := 0;
  signal n_errors   : natural := 0;
  signal n_ref      : natural := 0;   -- output pixels from REF
  signal n_dut      : natural := 0;   -- output pixels from DUT
begin

  clk_in <= not clk_in after CLK_PERIOD / 2 when not sim_done;

  u_clk : entity work.clk_gen(rtl)
    port map(clk_in => clk_in, rst => rst, kernel_mode => kernel_mode,
             clk_fast => clk_fast, clk_slow => clk_slow, phase => phase);

  dut : entity work.depthwise_conv(rtl)
    generic map(G_CHANNELS => CH)
    port map(
      clk => clk_fast, clk_mac => clk_slow, phase => phase, rst => rst,
      kernel_mode => kernel_mode, din_valid => dut_valid, din => dut_din,
      weight => weight, bias => bias, scalar => scalar,
      dout_valid => dut_dout_valid, dout => dut_dout
    );

  ref : entity work.depthwise_conv_ref(rtl)
    generic map(G_CHANNELS => CH)
    port map(
      clk => clk_fast, rst => rst,
      kernel_mode => kernel_mode, din_valid => ref_valid, din => ref_din,
      weight => weight, bias => bias, scalar => scalar,
      dout_valid => ref_dout_valid, dout => ref_dout
    );

  ---------------------------------------------------------------------------
  -- Stimulus
  ---------------------------------------------------------------------------
  stim : process
    variable s1 : positive := 17;
    variable s2 : positive := 5;
    variable x  : real;
    variable region : t_int_arr(0 to CH*12 - 1);   -- 3x4 region per channel
    variable v      : std_logic;

    impure function rnd(lo, hi : integer) return integer is
      variable r : integer;
    begin
      uniform(s1, s2, x);
      r := lo + integer(floor(x * real(hi - lo + 1)));
      if r > hi then r := hi; end if;
      return r;
    end function;

    procedure idle_fast(n : natural) is
    begin
      for k in 1 to n loop
        wait until falling_edge(clk_fast);
        dut_valid <= '0';
        ref_valid <= '0';
      end loop;
    end procedure;

  begin
    -- static parameters
    for i in 0 to CH*NW - 1 loop
      weight(i) <= to_signed(rnd(-128, 127), C_DIN_WIDTH);
    end loop;
    for c in 0 to CH - 1 loop
      bias(c)   <= to_signed(rnd(-5000, 5000), C_DOUT_WIDTH);
      scalar(c) <= to_signed(rnd(2000000, 10000000), 32);   -- about 0.001 - 0.005 in Q31
    end loop;

    kernel_mode <= KERNEL_3X3;
    idle_fast(6);
    rst <= '0';
    idle_fast(4);

    for phase_no in 1 to 3 loop

      if phase_no = 2 then
        ------------------------------------------------------------------
        -- 5x5: one window per fast cycle to both
        ------------------------------------------------------------------
        report "Phase 2: 5x5";
        idle_fast(40);                         -- drain
        kernel_mode <= KERNEL_5X5;
        idle_fast(4);
        for n in 1 to N_5X5 loop
          wait until falling_edge(clk_fast);
          if rnd(0, 9) < 8 then v := '1'; else v := '0'; end if;
          for c in 0 to CH - 1 loop
            for p in 0 to NW - 1 loop
              dut_din(c)(p) <= to_signed(rnd(-128, 127), C_DIN_WIDTH);
            end loop;
          end loop;
          wait for 0 ns;                        -- let dut_din update before copying
          ref_din   <= dut_din;
          dut_valid <= v;
          ref_valid <= v;
        end loop;

      else
        ------------------------------------------------------------------
        -- 3x3: DUT gets a pair per slow cycle, REF gets two windows
        ------------------------------------------------------------------
        report "Phase " & integer'image(phase_no) & ": 3x3";
        if phase_no = 3 then
          idle_fast(40);                       -- drain
          kernel_mode <= KERNEL_3X3;
          idle_fast(4);
        end if;

        for j in 1 to N_PAIRS loop
          if rnd(0, 9) < 8 then v := '1'; else v := '0'; end if;
          for i in 0 to CH*12 - 1 loop
            region(i) := rnd(-128, 127);
          end loop;

          -- falling edge of the slow clock = also a falling edge of the fast clock
          wait until falling_edge(clk_slow);

          for c in 0 to CH - 1 loop
            for p in 0 to NW - 1 loop
              dut_din(c)(p) <= to_signed(rnd(-128, 127), C_DIN_WIDTH);   -- unused positions: junk
              ref_din(c)(p) <= to_signed(rnd(-128, 127), C_DIN_WIDTH);
            end loop;
            for r in 0 to 2 loop
              -- DUT: 3x4 region at rows 1-3, cols 0-3
              for k in 0 to 3 loop
                dut_din(c)((r+1)*5 + k) <= to_signed(region(c*12 + r*4 + k), C_DIN_WIDTH);
              end loop;
              -- REF: window x = region cols 0-2, placed where acc_mac reads
              -- window A in 3x3 mode (rows 1-3, cols 0-2)
              for k in 0 to 2 loop
                ref_din(c)((r+1)*5 + k) <= to_signed(region(c*12 + r*4 + k), C_DIN_WIDTH);
              end loop;
            end loop;
          end loop;
          dut_valid <= v;
          ref_valid <= v;

          -- next fast cycle: REF window x+1 = region cols 1-3
          -- (DUT inputs stay for the whole slow cycle)
          wait until falling_edge(clk_fast);
          for c in 0 to CH - 1 loop
            for r in 0 to 2 loop
              for k in 0 to 2 loop
                ref_din(c)((r+1)*5 + k) <= to_signed(region(c*12 + r*4 + k + 1), C_DIN_WIDTH);
              end loop;
            end loop;
          end loop;
          ref_valid <= v;
        end loop;
      end if;
    end loop;

    idle_fast(60);

    report "Compared " & integer'image(n_compared) & " output pixels (" &
           integer'image(CH) & " channels each)";
    if n_ref /= n_dut then
      report "different number of output pixels: ref " & integer'image(n_ref) &
             ", dut " & integer'image(n_dut) severity error;
    end if;
    if n_errors = 0 and n_compared > 0 and n_ref = n_dut then
      report "TEST PASSED" severity note;
    else
      report "TEST FAILED with " & integer'image(n_errors) & " errors" severity failure;
    end if;
    sim_done <= true;
    wait;
  end process;

  ---------------------------------------------------------------------------
  -- Monitor: compare the two output streams in order
  ---------------------------------------------------------------------------
  monitor : process
    constant QN : natural := 4096;
    type t_q is array (0 to QN - 1) of t_int_arr(0 to CH - 1);
    variable qr, qd       : t_q;
    variable wr, rr       : natural := 0;
    variable wd, rd       : natural := 0;
    variable errs, cmp    : natural := 0;
  begin
    wait until falling_edge(clk_fast);
    if ref_dout_valid = '1' then
      for c in 0 to CH - 1 loop qr(wr mod QN)(c) := to_integer(ref_dout(c)); end loop;
      wr := wr + 1;
    end if;
    if dut_dout_valid = '1' then
      for c in 0 to CH - 1 loop qd(wd mod QN)(c) := to_integer(dut_dout(c)); end loop;
      wd := wd + 1;
    end if;
    while rr < wr and rd < wd loop
      for c in 0 to CH - 1 loop
        if qr(rr mod QN)(c) /= qd(rd mod QN)(c) then
          report "output pixel " & integer'image(rr) & ", channel " & integer'image(c) &
                 ": ref " & integer'image(qr(rr mod QN)(c)) &
                 ", dut " & integer'image(qd(rd mod QN)(c)) severity error;
          errs := errs + 1;
        end if;
      end loop;
      rr := rr + 1; rd := rd + 1; cmp := cmp + 1;
    end loop;
    n_compared <= cmp;
    n_ref      <= wr;
    n_dut      <= wd;
    n_errors   <= errs;
  end process;

end architecture sim;