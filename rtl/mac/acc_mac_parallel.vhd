--parallel design
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.conv_package.all;

-- 25 multipliers + split CSA tree.
--
-- 5x5 mode: multiplier i computes din_act(i) * din_weight(i), all 25 summed.
--
-- 3x3 mode: two horizontally adjacent 3x3 windows (pixel x and x+1) per cycle,
--           sharing the same 9 weights.
--   Input contract in 3x3 mode (indices in the 5x5 grid, idx = r*5 + c):
--     din_act    rows 1-3, cols 0-3  (5-8, 10-13, 15-18) : the 3x4 input region
--     din_weight rows 1-3, cols 1-3  (6-8, 11-13, 16-18) : the 9 weights (as before)
--     all other positions are ignored.
--   Window A = pixel x   = act cols 0-2 (centre at col 1)
--   Window B = pixel x+1 = act cols 1-3 (centre at col 2)
--   Why cols 0-3: after the line buffer has shifted in a pixel pair
--   (x+2, x+3), the newest pixel x+3 is in col 4, so x is in col 1 and
--   x+1 in col 2.
--   Window B uses the centre multipliers directly (no muxes).
--   Window A uses 9 of the outer multipliers.
--   The remaining 7 outer multipliers get zero on both inputs (operand
--   isolation at the multiplier inputs, so they do not toggle).

entity acc_mac is
    port(
        clk         : in  std_logic;
        rst         : in  std_logic;

        kernel_mode : in  t_kernel_mode;   -- change only when the pipeline is empty
        din_valid   : in  std_logic;       -- window A / 5x5 valid
        din_valid_b : in  std_logic;       -- window B valid (3x3 mode; low for the
                                           -- last pixel of a row with odd width)
        din_act     : in  t_signed_array(0 to MAX_KERNEL_SIZE*MAX_KERNEL_SIZE - 1)(C_DIN_WIDTH - 1 downto 0);
        din_weight  : in  t_signed_array(0 to MAX_KERNEL_SIZE*MAX_KERNEL_SIZE - 1)(C_WEIGHT_WIDTH - 1 downto 0);

        dout_valid  : out std_logic;       -- result A (3x3) or the 5x5 result
        dout        : out signed(C_DOUT_WIDTH - 1 downto 0);
        dout1_valid : out std_logic;       -- result B (3x3 only)
        dout1       : out signed(C_DOUT_WIDTH - 1 downto 0)
    );
end entity acc_mac;

architecture rtl of acc_mac is
    constant N  : natural := MAX_KERNEL_SIZE*MAX_KERNEL_SIZE;   -- 25
    constant PW : natural := C_DIN_WIDTH + C_WEIGHT_WIDTH;      -- product width

    type t_int_array is array (natural range <>) of integer;

    -- Source index into din_act / din_weight for each multiplier in 3x3 mode.
    -- -1 = multiplier isolated in 3x3 mode.
    --   A(r,k): act from (r+1)*5+k,     weight from (r+1)*5+(k+1)
    --           on multipliers 5, 0, 1 (row 0), 10, 2, 3 (row 1), 15, 4, 9 (row 2)
    --   B(r,k): multiplier (r+1)*5+(k+1), act and weight from the same index
    -- mult:                   0  1  2  3  4  5  6  7  8  9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24
    constant ACT_SRC_3X3 : t_int_array(0 to 24) :=
                           ( 6, 7,11,12,16, 5, 6, 7, 8,17,10,11,12,13,-1,15,16,17,18,-1,-1,-1,-1,-1,-1);
    constant W_SRC_3X3   : t_int_array(0 to 24) :=
                           ( 7, 8,12,13,17, 6, 6, 7, 8,18,11,11,12,13,-1,16,16,17,18,-1,-1,-1,-1,-1,-1);

    -- Order of the products into the tree: subtree A (9), B (9), C (7).
    -- In 5x5 mode this is only a permutation, so the total sum is unchanged.
    constant TREE_ORDER  : t_int_array(0 to 24) :=
                           ( 5, 0, 1,10, 2, 3,15, 4, 9,      -- A (pixel x)
                             6, 7, 8,11,12,13,16,17,18,      -- B (pixel x+1)
                            14,19,20,21,22,23,24);           -- C

    signal mode_3x3        : std_logic;

    signal act_m           : t_signed_array(0 to N - 1)(C_DIN_WIDTH - 1 downto 0);
    signal w_m             : t_signed_array(0 to N - 1)(C_WEIGHT_WIDTH - 1 downto 0);
    signal product         : t_signed_array(0 to N - 1)(PW - 1 downto 0);
    signal product_reg     : t_signed_array(0 to N - 1)(PW - 1 downto 0);
    signal tree_in         : t_signed_array(0 to N - 1)(PW - 1 downto 0);

    signal product_valid   : std_logic;
    signal product_valid_b : std_logic;
begin

    mode_3x3 <= '1' when kernel_mode = KERNEL_3X3 else '0';

    ---------------------------------------------------------------------------
    -- Input muxes, operand isolation and multipliers
    ---------------------------------------------------------------------------
    gen_mul : for i in 0 to N - 1 generate

        -- Unused in 3x3 mode: force both operands to zero
        gen_iso : if ACT_SRC_3X3(i) < 0 generate
            act_m(i) <= din_act(i)    when mode_3x3 = '0' else (others => '0');
            w_m(i)   <= din_weight(i) when mode_3x3 = '0' else (others => '0');
        end generate;

        -- Used in 3x3 mode. Where the source index equals i (window B),
        -- both branches are the same signal and the mux disappears in synthesis.
        gen_use : if ACT_SRC_3X3(i) >= 0 generate
            act_m(i) <= din_act(i)    when mode_3x3 = '0' else din_act(ACT_SRC_3X3(i));
            w_m(i)   <= din_weight(i) when mode_3x3 = '0' else din_weight(W_SRC_3X3(i));
        end generate;

        product(i) <= act_m(i) * w_m(i);
    end generate;

    ---------------------------------------------------------------------------
    -- Product register
    ---------------------------------------------------------------------------
    p_multiply : process(clk)
    begin
        if rising_edge(clk) then
            product_valid   <= din_valid;
            product_valid_b <= din_valid and din_valid_b;

            if din_valid = '1' then
                product_reg <= product;
            end if;

            if rst = '1' then
                product_valid   <= '0';
                product_valid_b <= '0';
            end if;
        end if;
    end process;

    -- Reorder into the subtree groups (wiring only)
    gen_order : for j in 0 to N - 1 generate
        tree_in(j) <= product_reg(TREE_ORDER(j));
    end generate;

    ---------------------------------------------------------------------------
    -- Adder tree
    ---------------------------------------------------------------------------
    accumulate : entity work.csa_split(rtl)
        generic map(
            G_DIN_WIDTH  => PW,
            G_DOUT_WIDTH => C_DOUT_WIDTH
        )
        port map(
            clk         => clk,
            rst         => rst,
            mode_3x3    => mode_3x3,
            din_valid   => product_valid,
            din_valid_b => product_valid_b,
            din         => tree_in,
            dout0_valid => dout_valid,
            dout0       => dout,
            dout1_valid => dout1_valid,
            dout1       => dout1
        );

end architecture rtl;