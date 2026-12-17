library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;
use work.conv_package.all;

-- Self-checking testbench for the double-shift line_buffer.
--
-- Two instances of line_buffer run side by side on the same clock:
--   ref : 5x5 mode, one pixel per shift (the original behaviour)
--   dut : 3x3 mode, two pixels per shift
-- Every pixel pair is given to ref over two cycles and to dut in one cycle.
-- After each pair, the full 25-element window of both must be identical.
-- Pairs are random: new pixels (din_valid), padding shifts (shift_en) or idle.
-- Requires VHDL-2008.

entity tb_line_buffer is
end entity tb_line_buffer;

architecture sim of tb_line_buffer is
  constant CLK_PERIOD : time    := 10 ns;
  constant ROW_SIZE   : natural := 32;
  constant N_PAIRS    : natural := 3000;
  constant NW         : natural := MAX_KERNEL_SIZE * MAX_KERNEL_SIZE;

  signal clk      : std_logic := '0';
  signal rst      : std_logic := '1';
  signal sim_done : boolean   := false;

  -- reference (5x5 mode, single shift)
  signal ref_valid, ref_shift : std_logic := '0';
  signal ref_din              : signed(C_DIN_WIDTH - 1 downto 0) := (others => '0');
  signal ref_dout             : t_signed_array(0 to NW - 1)(C_DIN_WIDTH - 1 downto 0);

  -- device under test (3x3 mode, double shift)
  signal dut_valid, dut_shift : std_logic := '0';
  signal dut_din, dut_din1    : signed(C_DIN_WIDTH - 1 downto 0) := (others => '0');
  signal dut_dout             : t_signed_array(0 to NW - 1)(C_DIN_WIDTH - 1 downto 0);
begin

  clk <= not clk after CLK_PERIOD / 2 when not sim_done;

  ref : entity work.line_buffer(rtl)
    generic map(G_ROW_SIZE => ROW_SIZE)
    port map(
      clk => clk, rst => rst, kernel_mode => KERNEL_5X5,
      shift_en => ref_shift, din_valid => ref_valid,
      din => ref_din, din1 => (others => '0'), dout => ref_dout
    );

  dut : entity work.line_buffer(rtl)
    generic map(G_ROW_SIZE => ROW_SIZE)
    port map(
      clk => clk, rst => rst, kernel_mode => KERNEL_3X3,
      shift_en => dut_shift, din_valid => dut_valid,
      din => dut_din, din1 => dut_din1, dout => dut_dout
    );

  stim : process
    variable s1     : positive := 3;
    variable s2     : positive := 11;
    variable errors : natural  := 0;
    variable p0, p1 : integer;
    variable op     : integer;   -- 0 = new pixels, 1 = shift_en, 2 = idle
    variable x      : real;

    impure function rnd(lo, hi : integer) return integer is
      variable r : integer;
    begin
      uniform(s1, s2, x);
      r := lo + integer(floor(x * real(hi - lo + 1)));
      if r > hi then r := hi; end if;
      return r;
    end function;

    procedure set_ref(op_i : integer; pix : integer) is
    begin
      ref_valid <= '0'; ref_shift <= '0';
      if op_i = 0 then ref_valid <= '1'; elsif op_i = 1 then ref_shift <= '1'; end if;
      ref_din <= to_signed(pix, C_DIN_WIDTH);
    end procedure;

  begin
    rst <= '1';
    for k in 1 to 3 loop wait until falling_edge(clk); end loop;
    rst <= '0';

    for j in 1 to N_PAIRS loop
      p0 := rnd(-128, 127);
      p1 := rnd(-128, 127);
      op := rnd(0, 9);
      if op < 8 then op := 0; elsif op = 8 then op := 1; else op := 2; end if;

      -- cycle 1: first pixel to ref, dut does nothing
      wait until falling_edge(clk);
      set_ref(op, p0);
      dut_valid <= '0'; dut_shift <= '0';

      -- cycle 2: second pixel to ref, both pixels to dut
      wait until falling_edge(clk);
      set_ref(op, p1);
      dut_valid <= '0'; dut_shift <= '0';
      if op = 0 then dut_valid <= '1'; elsif op = 1 then dut_shift <= '1'; end if;
      dut_din  <= to_signed(p0, C_DIN_WIDTH);
      dut_din1 <= to_signed(p1, C_DIN_WIDTH);

      -- after the next rising edge both have processed the pair: compare
      wait until falling_edge(clk);
      ref_valid <= '0'; ref_shift <= '0';
      dut_valid <= '0'; dut_shift <= '0';
      for i in 0 to NW - 1 loop
        if ref_dout(i) /= dut_dout(i) then
          report "pair " & integer'image(j) & ", window position " & integer'image(i) &
                 ": ref " & integer'image(to_integer(ref_dout(i))) &
                 ", dut " & integer'image(to_integer(dut_dout(i))) severity error;
          errors := errors + 1;
        end if;
      end loop;
    end loop;

    if errors = 0 then
      report "TEST PASSED (" & integer'image(N_PAIRS) & " pairs)" severity note;
    else
      report "TEST FAILED with " & integer'image(errors) & " errors" severity failure;
    end if;
    sim_done <= true;
    wait;
  end process;

end architecture sim;