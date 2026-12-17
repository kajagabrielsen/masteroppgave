library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;
use work.conv_package.all;

-- Self-checking testbench for conv_cu.
--
-- Phase 1 (5x5): the new conv_cu must behave exactly like the original
--                (conv_cu_orig), cycle by cycle, on all outputs.
-- Both phases : every pad_en pulse is checked against a model:
--                windows must come in order (row by row), and pad_sel must
--                mark exactly the window positions that are outside the image.
--                5x5: centres x = 0,1,2,...   3x3: window A centres x = 0,2,4,...
--                     (in 3x3 the window A centre is in column 1 of the 5x5 grid)
-- Phase 2 (3x3): one pixel pair per din_valid.
--
-- Random gaps in din_valid. Several frames per phase.
-- Single clock here (clk_mac = clk), the clock domains are tested elsewhere.


entity tb_conv_cu is
end entity tb_conv_cu;

architecture sim of tb_conv_cu is
  constant CLK_PERIOD : time    := 10 ns;
  constant G          : natural := 8;      -- image width/height
  constant K          : natural := MAX_KERNEL_SIZE;
  constant PAD        : integer := (K - 1) / 2;
  constant N_FRAMES   : natural := 4;

  signal clk         : std_logic := '0';
  signal rst         : std_logic := '1';
  signal sim_done    : boolean   := false;
  signal kernel_mode : t_kernel_mode := KERNEL_5X5;
  signal check_orig  : boolean := true;    -- compare with conv_cu_orig (phase 1 only)

  signal din_valid, din_sof, din_eof, dout_conv_valid : std_logic := '0';

  signal n_shift_en, o_shift_en, n_pad_en, o_pad_en : std_logic;
  signal n_pad_sel, o_pad_sel : std_logic_vector(0 to K*K - 1);
  signal n_dout_valid, o_dout_valid, n_dout_sof, o_dout_sof, n_dout_eof, o_dout_eof : std_logic;

  signal n_errors : natural := 0;
  signal n_events : natural := 0;
begin

  clk <= not clk after CLK_PERIOD / 2 when not sim_done;

  dut : entity work.conv_cu(rtl)
    generic map(G_IN_ROW_SIZE => G, G_OUT_ROW_SIZE => G)
    port map(
      rst => rst, clk_mac => clk, clk => clk, kernel_mode => kernel_mode,
      din_valid => din_valid, dout_conv_valid => dout_conv_valid,
      din_sof => din_sof, din_eof => din_eof,
      shift_en => n_shift_en, pad_en => n_pad_en, pad_sel => n_pad_sel,
      dout_valid => n_dout_valid, dout_sof => n_dout_sof, dout_eof => n_dout_eof
    );

  orig : entity work.conv_cu_orig(rtl)
    generic map(G_IN_ROW_SIZE => G, G_OUT_ROW_SIZE => G)
    port map(
      rst => rst, clk => clk,
      din_valid => din_valid, dout_conv_valid => dout_conv_valid,
      din_sof => din_sof, din_eof => din_eof,
      shift_en => o_shift_en, pad_en => o_pad_en, pad_sel => o_pad_sel,
      dout_valid => o_dout_valid, dout_sof => o_dout_sof, dout_eof => o_dout_eof
    );

  ---------------------------------------------------------------------------
  -- Stimulus: frames of pixels (5x5) or pixel pairs (3x3)
  ---------------------------------------------------------------------------
  stim : process
    variable s1 : positive := 9;
    variable s2 : positive := 21;
    variable x  : real;
    variable n_steps : natural;

    procedure cycle is
    begin
      wait until falling_edge(clk);
      uniform(s1, s2, x);
      if x < 0.3 then dout_conv_valid <= '1'; else dout_conv_valid <= '0'; end if;
    end procedure;

    procedure run_frames(three : boolean) is
    begin
      if three then n_steps := G * G / 2; else n_steps := G * G; end if;
      for f in 1 to N_FRAMES loop
        for n in 0 to n_steps - 1 loop
          -- random gap before the pixel (pair)
          uniform(s1, s2, x);
          while x < 0.25 loop
            cycle;
            din_valid <= '0'; din_sof <= '0'; din_eof <= '0';
            uniform(s1, s2, x);
          end loop;
          cycle;
          din_valid <= '1';
          if n = 0 then din_sof <= '1'; else din_sof <= '0'; end if;
          if n = n_steps - 1 then din_eof <= '1'; else din_eof <= '0'; end if;
        end loop;
        cycle;
        din_valid <= '0'; din_sof <= '0'; din_eof <= '0';
        for i in 1 to 6 * G loop cycle; end loop;   -- let the frame finish (flush)
      end loop;
    end procedure;

  begin
    rst <= '1';
    for i in 1 to 4 loop cycle; end loop;
    rst <= '0';

    report "Phase 1: 5x5";
    kernel_mode <= KERNEL_5X5;
    check_orig  <= true;
    run_frames(false);

    report "Phase 2: 3x3";
    check_orig  <= false;
    kernel_mode <= KERNEL_3X3;
    for i in 1 to 4 loop cycle; end loop;
    run_frames(true);

    for i in 1 to 10 loop cycle; end loop;
    report "Checked " & integer'image(n_events) & " windows";
    if n_errors = 0 and n_events = N_FRAMES * G * G + N_FRAMES * G * G / 2 then
      report "TEST PASSED" severity note;
    else
      report "TEST FAILED: " & integer'image(n_errors) & " errors, " &
             integer'image(n_events) & " windows, expected " &
             integer'image(N_FRAMES * G * G + N_FRAMES * G * G / 2) severity failure;
    end if;
    sim_done <= true;
    wait;
  end process;

  ---------------------------------------------------------------------------
  -- Checker
  ---------------------------------------------------------------------------
  check : process
    variable errs   : natural := 0;
    variable events : natural := 0;
    variable k_ev   : natural := 0;    -- window number within the frame
    variable step, x_off, per_row : natural;
    variable cx, cy, px, py : integer;
    variable exp_sel : std_logic_vector(0 to K*K - 1);
    variable last_mode : t_kernel_mode := KERNEL_5X5;
  begin
    wait until falling_edge(clk);

    if kernel_mode /= last_mode then
      k_ev := 0;                       -- new mode: windows start from (0,0)
      last_mode := kernel_mode;
    end if;

    -- 1) identical to the original in 5x5 mode
    if check_orig and rst = '0' then
      if n_shift_en /= o_shift_en or n_pad_en /= o_pad_en or n_pad_sel /= o_pad_sel or
         n_dout_valid /= o_dout_valid or n_dout_sof /= o_dout_sof or n_dout_eof /= o_dout_eof then
        report "differs from the original conv_cu at " & time'image(now) severity error;
        errs := errs + 1;
      end if;
    end if;

    -- 2) every window checked against the model
    if n_pad_en = '1' then
      if kernel_mode = KERNEL_3X3 then step := 2; x_off := 1; else step := 1; x_off := 0; end if;
      per_row := G / step;
      cy := k_ev / per_row;
      cx := (k_ev mod per_row) * step;
      for r in 0 to K - 1 loop
        for c in 0 to K - 1 loop
          px := cx + (c - PAD) + x_off;
          py := cy + (r - PAD);
          if px < 0 or px >= G or py < 0 or py >= G then
            exp_sel(r*K + c) := '1';
          else
            exp_sel(r*K + c) := '0';
          end if;
        end loop;
      end loop;
      if n_pad_sel /= exp_sel then
        report "window " & integer'image(k_ev) & " (x=" & integer'image(cx) &
               ", y=" & integer'image(cy) & "): pad_sel wrong" severity error;
        errs := errs + 1;
      end if;
      events := events + 1;
      k_ev := (k_ev + 1) mod (per_row * G);
    end if;

    n_errors <= errs;
    n_events <= events;
  end process;

end architecture sim;