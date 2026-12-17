library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.conv_package.all;

-- 25-input pipelined CSA adder tree (MAX_KERNEL_SIZE = 5).


entity csa is
  generic(
    G_DIN_WIDTH  : natural;     -- width of the output from multiplier so 8x8 = 16 bits
    G_DOUT_WIDTH : natural      -- accumulator/output width, for 8x8 this is 20 bits
  );
  port(
    clk        : in  std_logic;
    rst        : in  std_logic;

    din_valid  : in  std_logic;
    din        : in  t_signed_array(0 to MAX_KERNEL_SIZE*MAX_KERNEL_SIZE-1)(G_DIN_WIDTH - 1 downto 0);

    dout_valid : out std_logic;
    dout       : out signed(C_DOUT_WIDTH-1 downto 0)
  );
end entity csa;

architecture rtl of csa is
  -- All levels at full output width (see header)
  constant W0 : natural := G_DOUT_WIDTH;
  constant W1 : natural := G_DOUT_WIDTH;
  constant W2 : natural := G_DOUT_WIDTH;
  constant W3 : natural := G_DOUT_WIDTH;

  -- Inputs sign-extended to full width
  signal x        : t_signed_array(0 to MAX_KERNEL_SIZE*MAX_KERNEL_SIZE-1)(W0-1 downto 0);

  -- Stage 0: 24 inputs -> 16 (8 CSAs), din(24) passes through
  signal stage0   : t_signed_array(0 to 15)(W0-1 downto 0);
  signal stage0_r : t_signed_array(0 to 15)(W0-1 downto 0);
  signal din24_r  : signed(W0-1 downto 0);                     -- NY: din(24) forsinket (ce0)

  -- Stage 1: 17 -> 12 (5 CSAs + stage0_r(14),(15) pass through)
  signal stage1   : t_signed_array(0 to 9)(W1-1 downto 0);
  signal stage1_r : t_signed_array(0 to 9)(W1-1 downto 0);
  signal stage0_p : t_signed_array(0 to 1)(W0-1 downto 0);     -- NY: stage0_r(14),(15) forsinket (ce1)

  -- Stage 2: 12 -> 8 (4 CSAs)
  signal stage2   : t_signed_array(0 to 7)(W2-1 downto 0);
  signal stage2_r : t_signed_array(0 to 7)(W2-1 downto 0);

  -- Stage 3: 8 -> 6 (2 CSAs + stage2_r(6),(7) pass through)
  signal stage3   : t_signed_array(0 to 3)(W3-1 downto 0);
  signal stage3_r : t_signed_array(0 to 3)(W3-1 downto 0);
  signal stage2_p : t_signed_array(0 to 1)(W2-1 downto 0);     -- NY: stage2_r(6),(7) forsinket (ce3)

  -- Stage 4: 6 -> 4 (2 CSAs)
  signal stage4   : t_signed_array(0 to 3)(W3-1 downto 0);
  signal stage4_r : t_signed_array(0 to 3)(W3-1 downto 0);

  -- Stage 5: 4 -> 3 (1 CSA + stage4_r(3) pass through)
  signal stage5   : t_signed_array(0 to 1)(W3-1 downto 0);
  signal stage5_r : t_signed_array(0 to 1)(W3-1 downto 0);
  signal stage4_p : signed(W3-1 downto 0);                     -- NY: stage4_r(3) forsinket (ce5)

  -- Stage 6: 3 -> 2 (1 CSA)
  signal stage6   : t_signed_array(0 to 1)(W3-1 downto 0);

  -- Final CPA register
  signal dout_r : signed(C_DOUT_WIDTH-1 downto 0);

  -- Valid pipeline
  signal valid_reg : std_logic_vector(7 downto 0);

  -- Per-stage clock enables derived from valid pipeline
  signal ce0, ce1, ce2, ce3, ce4, ce5, ce6 : std_logic;

begin

  process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        valid_reg <= (others => '0');
      else
        valid_reg <= valid_reg(6 downto 0) & din_valid;
      end if;
    end if;
  end process;

  ce0 <= din_valid;          -- stage 0 registers
  ce1 <= valid_reg(0);       -- stage 1 registers
  ce2 <= valid_reg(1);       -- stage 2 registers
  ce3 <= valid_reg(2);       -- stage 3 registers
  ce4 <= valid_reg(3);       -- stage 4 registers
  ce5 <= valid_reg(4);       -- stage 5 registers
  ce6 <= valid_reg(5);       -- final CPA register (dout_r)

  -- dout_r oppdateres paa ce6 = valid_reg(5), og er gyldig i syklusen etter,
  -- naar valid_reg(6) er '1'. (Var valid_reg(7), en syklus for sent.)
  dout_valid <= valid_reg(6);

-- Sign extension of the inputs
  gen_ext : for i in 0 to MAX_KERNEL_SIZE*MAX_KERNEL_SIZE-1 generate
    x(i) <= resize(din(i), W0);
  end generate;

-- STAGE 0 (combinational) + registers
  csa0_0 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W0)
    port map(a => x(0),  b => x(1), c => x(2),  s => stage0(0),  co => stage0(1));
  csa0_1 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W0)
    port map(a => x(3),  b => x(4), c => x(5),  s => stage0(2),  co => stage0(3));
  csa0_2 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W0)
    port map(a => x(6),  b => x(7), c => x(8),  s => stage0(4),  co => stage0(5));
  csa0_3 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W0)
    port map(a => x(9),  b => x(10), c => x(11), s => stage0(6),  co => stage0(7));
  csa0_4 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W0)
    port map(a => x(12),  b => x(13), c => x(14), s => stage0(8),  co => stage0(9));
  csa0_5 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W0)
    port map(a => x(15),  b => x(16), c => x(17), s => stage0(10), co => stage0(11));
  csa0_6 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W0)
    port map(a => x(18),  b => x(19), c => x(20), s => stage0(12), co => stage0(13));
  csa0_7 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W0)
    port map(a => x(21),  b => x(22), c => x(23), s => stage0(14), co => stage0(15));

  process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        stage0_r <= (others => (others => '0'));
        din24_r  <= (others => '0');
      elsif ce0 = '1' then
        stage0_r <= stage0;
        din24_r  <= x(24);
      end if;
    end if;
  end process;

-- STAGE 1 (combinational) + registers
  csa1_0 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W1)
    port map(
      a  => resize(din24_r, W1),                   -- RETTET: var din(24) (uregistrert)
      b  => resize(stage0_r(0), W1),
      c  => resize(stage0_r(1), W1),
      s  => stage1(0),
      co => stage1(1)
    );
  csa1_1 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W1)
    port map(a => resize(stage0_r(2), W1),  b => resize(stage0_r(3), W1),  c => resize(stage0_r(4), W1),
             s => stage1(2), co => stage1(3));
  csa1_2 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W1)
    port map(a => resize(stage0_r(5), W1),  b => resize(stage0_r(6), W1),  c => resize(stage0_r(7), W1),
             s => stage1(4), co => stage1(5));
  csa1_3 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W1)
    port map(a => resize(stage0_r(8), W1),  b => resize(stage0_r(9), W1),  c => resize(stage0_r(10), W1),
             s => stage1(6), co => stage1(7));
  csa1_4 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W1)
    port map(a => resize(stage0_r(11), W1), b => resize(stage0_r(12), W1), c => resize(stage0_r(13), W1),
             s => stage1(8), co => stage1(9));

  process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        stage1_r <= (others => (others => '0'));
        stage0_p <= (others => (others => '0'));
      elsif ce1 = '1' then
        stage1_r <= stage1;
        stage0_p <= stage0_r(14 to 15);            -- NY
      end if;
    end if;
  end process;

-- STAGE 2 (combinational) + registers
  csa2_0 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W2)
    port map(
      a  => resize(stage0_p(0), W2),               -- RETTET: var stage0_r(14)
      b  => resize(stage0_p(1), W2),               -- RETTET: var stage0_r(15)
      c  => resize(stage1_r(0), W2),
      s  => stage2(0),
      co => stage2(1)
    );
  csa2_1 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W2)
    port map(a => resize(stage1_r(1), W2), b => resize(stage1_r(2), W2), c => resize(stage1_r(3), W2),
             s => stage2(2), co => stage2(3));
  csa2_2 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W2)
    port map(a => resize(stage1_r(4), W2), b => resize(stage1_r(5), W2), c => resize(stage1_r(6), W2),
             s => stage2(4), co => stage2(5));
  csa2_3 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W2)
    port map(a => resize(stage1_r(7), W2), b => resize(stage1_r(8), W2), c => resize(stage1_r(9), W2),
             s => stage2(6), co => stage2(7));

  process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        stage2_r <= (others => (others => '0'));
      elsif ce2 = '1' then
        stage2_r <= stage2;
      end if;
    end if;
  end process;

-- STAGE 3 (combinational) + registers
  csa3_0 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W3)
    port map(a => resize(stage2_r(0), W3), b => resize(stage2_r(1), W3), c => resize(stage2_r(2), W3),
             s => stage3(0), co => stage3(1));
  csa3_1 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W3)
    port map(a => resize(stage2_r(3), W3), b => resize(stage2_r(4), W3), c => resize(stage2_r(5), W3),
             s => stage3(2), co => stage3(3));

  process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        stage3_r <= (others => (others => '0'));
        stage2_p <= (others => (others => '0'));
      elsif ce3 = '1' then
        stage3_r <= stage3;
        stage2_p <= stage2_r(6 to 7);              -- NY
      end if;
    end if;
  end process;

-- STAGE 4 (combinational) + registers
  csa4_0 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W3)
    port map(
      a  => resize(stage2_p(0), W3),               -- RETTET: var stage2_r(6)
      b  => resize(stage2_p(1), W3),               -- RETTET: var stage2_r(7)
      c  => resize(stage3_r(0), W3),
      s  => stage4(0),
      co => stage4(1)
    );
  csa4_1 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W3)
    port map(a => resize(stage3_r(1), W3), b => resize(stage3_r(2), W3), c => resize(stage3_r(3), W3),
             s => stage4(2), co => stage4(3));

  process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        stage4_r <= (others => (others => '0'));
      elsif ce4 = '1' then
        stage4_r <= stage4;
      end if;
    end if;
  end process;

-- STAGE 5 (combinational) + registers
  csa5_0 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W3)
    port map(a => resize(stage4_r(0), W3), b => resize(stage4_r(1), W3), c => resize(stage4_r(2), W3),
             s => stage5(0), co => stage5(1));

  process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        stage5_r <= (others => (others => '0'));
        stage4_p <= (others => '0');
      elsif ce5 = '1' then
        stage5_r <= stage5;
        stage4_p <= stage4_r(3);                   -- NY
      end if;
    end if;
  end process;

-- STAGE 6 (combinational)
  csa6_0 : entity work.csa3(rtl) generic map(G_DIN_WIDTH => W3)
    port map(
      a  => resize(stage4_p, W3),                  -- RETTET: var stage4_r(3)
      b  => resize(stage5_r(0), W3),
      c  => resize(stage5_r(1), W3),
      s  => stage6(0),
      co => stage6(1)
    );

  -- Final CPA (registered) and output
  process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        dout_r <= (others => '0');
      elsif ce6 = '1' then
        dout_r <= resize(stage6(0) + stage6(1), C_DOUT_WIDTH);
      end if;
    end if;
  end process;

  dout <= dout_r;

end architecture;