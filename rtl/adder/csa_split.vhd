library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.conv_package.all;

-- 25-input pipelined CSA adder tree, split into three subtrees:
--   din(0..8)   : subtree A (9 inputs)  -> 3x3 window A (pixel x)
--   din(9..17)  : subtree B (9 inputs)  -> 3x3 window B (pixel x+1)
--   din(18..24) : subtree C (7 inputs)  -> only used in 5x5 mode
--
-- 5x5 mode: dout0 = A + B + C. Same latency as the old csa
--           (dout0_valid = valid_reg(6)).
-- 3x3 mode: dout0 = A, dout1 = B. Two cycles shorter latency
--           (dout0_valid = valid_reg(4)). The 5x5 combine stages and
--           subtree C are clock-enabled off.
--
-- All carry-save vectors use the full output width W. The CSA arithmetic
-- is then exact modulo 2^W, and the result is correct as long as the
-- final sum fits in W bits (25 * 16384 = 409600 < 2^19 for int8 x int8).
--
-- mode_3x3 must be stable while data is in the pipeline
-- (change mode only between layers, when the pipeline is empty).

entity csa_split is
  generic(
    G_DIN_WIDTH  : natural;     -- product width, 16 for 8x8
    G_DOUT_WIDTH : natural      -- accumulator/output width, 20 for 25 x (8x8)
  );
  port(
    clk         : in  std_logic;
    rst         : in  std_logic;

    mode_3x3    : in  std_logic;    -- std_logic from acc_mac
    din_valid   : in  std_logic;    -- window A / 5x5 valid
    din_valid_b : in  std_logic;    -- window B valid (3x3 mode, low at odd row end)
    din         : in  t_signed_array(0 to 24)(G_DIN_WIDTH - 1 downto 0);

    dout0_valid : out std_logic;
    dout0       : out signed(G_DOUT_WIDTH - 1 downto 0);
    dout1_valid : out std_logic;
    dout1       : out signed(G_DOUT_WIDTH - 1 downto 0)
  );
end entity csa_split;

architecture rtl of csa_split is
  constant W : natural := G_DOUT_WIDTH;

  -- Inputs sign-extended to full width
  signal x : t_signed_array(0 to 24)(W - 1 downto 0);

  -- Level 0: A 9->6, B 9->6, C 7->5
  signal a0, a0_r, b0, b0_r : t_signed_array(0 to 5)(W - 1 downto 0);
  signal c0, c0_r           : t_signed_array(0 to 4)(W - 1 downto 0);
  -- Level 1: A 6->4, B 6->4, C 5->4
  signal a1, a1_r, b1, b1_r, c1, c1_r : t_signed_array(0 to 3)(W - 1 downto 0);
  -- Level 2: 4->3 in each subtree
  signal a2, a2_r, b2, b2_r, c2, c2_r : t_signed_array(0 to 2)(W - 1 downto 0);
  -- Level 3: 3->2 in each subtree
  signal a3, a3_r, b3, b3_r, c3, c3_r : t_signed_array(0 to 1)(W - 1 downto 0);

  -- 3x3 mode: one CPA per window
  signal sum_a_r, sum_b_r : signed(W - 1 downto 0);

  -- 5x5 mode: combine the three subtrees, 6->4->3->2, then CPA
  signal d4, d4_r : t_signed_array(0 to 3)(W - 1 downto 0);
  signal d5, d5_r : t_signed_array(0 to 2)(W - 1 downto 0);
  signal d6       : t_signed_array(0 to 1)(W - 1 downto 0);
  signal sum_5_r  : signed(W - 1 downto 0);

  -- Valid pipelines
  signal valid_reg : std_logic_vector(6 downto 0);
  signal vb_reg    : std_logic_vector(4 downto 0);

  -- Clock enables
  signal mode_5x5 : std_logic;
  signal ce0, ce1, ce2, ce3         : std_logic;   -- subtrees A and B
  signal cec0, cec1, cec2, cec3     : std_logic;   -- subtree C (5x5 only)
  signal ce_3x3                     : std_logic;   -- 3x3 CPAs
  signal ce4, ce5, ce6              : std_logic;   -- 5x5 combine + CPA

begin

  mode_5x5 <= not mode_3x3;

  ---------------------------------------------------------------------------
  -- Valid pipelines and clock enables
  ---------------------------------------------------------------------------
  process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        valid_reg <= (others => '0');
        vb_reg    <= (others => '0');
      else
        valid_reg <= valid_reg(5 downto 0) & din_valid;
        vb_reg    <= vb_reg(3 downto 0) & (din_valid and din_valid_b);
      end if;
    end if;
  end process;

  ce0 <= din_valid;
  ce1 <= valid_reg(0);
  ce2 <= valid_reg(1);
  ce3 <= valid_reg(2);

  cec0 <= ce0 and mode_5x5;
  cec1 <= ce1 and mode_5x5;
  cec2 <= ce2 and mode_5x5;
  cec3 <= ce3 and mode_5x5;

  ce_3x3 <= valid_reg(3) and mode_3x3;

  ce4 <= valid_reg(3) and mode_5x5;
  ce5 <= valid_reg(4) and mode_5x5;
  ce6 <= valid_reg(5) and mode_5x5;

  ---------------------------------------------------------------------------
  -- Sign extension to full width
  ---------------------------------------------------------------------------
  gen_ext : for i in 0 to 24 generate
    x(i) <= resize(din(i), W);
  end generate;

  ---------------------------------------------------------------------------
  -- LEVEL 0 (combinational)
  ---------------------------------------------------------------------------
  gen_l0 : for g in 0 to 2 generate
    csa_a0 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W)
      port map(a => x(3*g), b => x(3*g+1), c => x(3*g+2),
               s => a0(2*g), co => a0(2*g+1));
    csa_b0 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W)
      port map(a => x(9+3*g), b => x(9+3*g+1), c => x(9+3*g+2),
               s => b0(2*g), co => b0(2*g+1));
  end generate;

  csa_c0_0 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W)
    port map(a => x(18), b => x(19), c => x(20), s => c0(0), co => c0(1));
  csa_c0_1 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W)
    port map(a => x(21), b => x(22), c => x(23), s => c0(2), co => c0(3));
  c0(4) <= x(24);                                  -- pass through

  ---------------------------------------------------------------------------
  -- LEVEL 1 (combinational)
  ---------------------------------------------------------------------------
  csa_a1_0 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W)
    port map(a => a0_r(0), b => a0_r(1), c => a0_r(2), s => a1(0), co => a1(1));
  csa_a1_1 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W)
    port map(a => a0_r(3), b => a0_r(4), c => a0_r(5), s => a1(2), co => a1(3));

  csa_b1_0 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W)
    port map(a => b0_r(0), b => b0_r(1), c => b0_r(2), s => b1(0), co => b1(1));
  csa_b1_1 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W)
    port map(a => b0_r(3), b => b0_r(4), c => b0_r(5), s => b1(2), co => b1(3));

  csa_c1_0 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W)
    port map(a => c0_r(0), b => c0_r(1), c => c0_r(2), s => c1(0), co => c1(1));
  c1(2) <= c0_r(3);                                -- pass through
  c1(3) <= c0_r(4);                                -- pass through

  ---------------------------------------------------------------------------
  -- LEVEL 2 (combinational)
  ---------------------------------------------------------------------------
  csa_a2 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W)
    port map(a => a1_r(0), b => a1_r(1), c => a1_r(2), s => a2(0), co => a2(1));
  a2(2) <= a1_r(3);

  csa_b2 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W)
    port map(a => b1_r(0), b => b1_r(1), c => b1_r(2), s => b2(0), co => b2(1));
  b2(2) <= b1_r(3);

  csa_c2 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W)
    port map(a => c1_r(0), b => c1_r(1), c => c1_r(2), s => c2(0), co => c2(1));
  c2(2) <= c1_r(3);

  ---------------------------------------------------------------------------
  -- LEVEL 3 (combinational): each subtree ends as a (sum, carry) pair
  ---------------------------------------------------------------------------
  csa_a3 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W)
    port map(a => a2_r(0), b => a2_r(1), c => a2_r(2), s => a3(0), co => a3(1));
  csa_b3 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W)
    port map(a => b2_r(0), b => b2_r(1), c => b2_r(2), s => b3(0), co => b3(1));
  csa_c3 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W)
    port map(a => c2_r(0), b => c2_r(1), c => c2_r(2), s => c3(0), co => c3(1));

  ---------------------------------------------------------------------------
  -- Pipeline registers, levels 0-3
  ---------------------------------------------------------------------------
  process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        a0_r <= (others => (others => '0'));  b0_r <= (others => (others => '0'));
        a1_r <= (others => (others => '0'));  b1_r <= (others => (others => '0'));
        a2_r <= (others => (others => '0'));  b2_r <= (others => (others => '0'));
        a3_r <= (others => (others => '0'));  b3_r <= (others => (others => '0'));
      else
        if ce0 = '1' then a0_r <= a0; b0_r <= b0; end if;
        if ce1 = '1' then a1_r <= a1; b1_r <= b1; end if;
        if ce2 = '1' then a2_r <= a2; b2_r <= b2; end if;
        if ce3 = '1' then a3_r <= a3; b3_r <= b3; end if;
      end if;
    end if;
  end process;

  process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        c0_r <= (others => (others => '0'));
        c1_r <= (others => (others => '0'));
        c2_r <= (others => (others => '0'));
        c3_r <= (others => (others => '0'));
      else
        if cec0 = '1' then c0_r <= c0; end if;
        if cec1 = '1' then c1_r <= c1; end if;
        if cec2 = '1' then c2_r <= c2; end if;
        if cec3 = '1' then c3_r <= c3; end if;
      end if;
    end if;
  end process;

  ---------------------------------------------------------------------------
  -- 3x3 MODE: one CPA per window (registered)
  ---------------------------------------------------------------------------
  process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        sum_a_r <= (others => '0');
        sum_b_r <= (others => '0');
      elsif ce_3x3 = '1' then
        sum_a_r <= a3_r(0) + a3_r(1);
        sum_b_r <= b3_r(0) + b3_r(1);
      end if;
    end if;
  end process;

  ---------------------------------------------------------------------------
  -- 5x5 MODE: combine A, B, C (6 -> 4 -> 3 -> 2), then CPA
  ---------------------------------------------------------------------------
  csa_d4_0 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W)
    port map(a => a3_r(0), b => a3_r(1), c => b3_r(0), s => d4(0), co => d4(1));
  csa_d4_1 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W)
    port map(a => b3_r(1), b => c3_r(0), c => c3_r(1), s => d4(2), co => d4(3));

  csa_d5 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W)
    port map(a => d4_r(0), b => d4_r(1), c => d4_r(2), s => d5(0), co => d5(1));
  d5(2) <= d4_r(3);

  csa_d6 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W)
    port map(a => d5_r(0), b => d5_r(1), c => d5_r(2), s => d6(0), co => d6(1));

  process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        d4_r    <= (others => (others => '0'));
        d5_r    <= (others => (others => '0'));
        sum_5_r <= (others => '0');
      else
        if ce4 = '1' then d4_r <= d4; end if;
        if ce5 = '1' then d5_r <= d5; end if;
        if ce6 = '1' then sum_5_r <= d6(0) + d6(1); end if;
      end if;
    end if;
  end process;

  ---------------------------------------------------------------------------
  -- Outputs
  ---------------------------------------------------------------------------
  dout0       <= sum_a_r      when mode_3x3 = '1' else sum_5_r;
  dout0_valid <= valid_reg(4) when mode_3x3 = '1' else valid_reg(6);

  dout1       <= sum_b_r;
  dout1_valid <= vb_reg(4) and mode_3x3;

end architecture rtl;