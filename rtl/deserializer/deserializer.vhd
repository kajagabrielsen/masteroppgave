library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.conv_package.all;

-- Deserializer: the opposite of the serializer in depthwise_conv.
-- Sits at the input of dws_layer, in the FAST clock domain.
--
-- In:  one pixel (all channels) per din_valid, at most one per fast cycle.
-- Out: to the slow domain.
--
-- 5x5 mode: just a register. dout0 = the pixel, dout_valid = din_valid.
--           (clk_slow = clk_fast, so every fast edge is also a slow edge.)
--
-- 3x3 mode: collects two pixels into a pair.
--           dout0 = pixel x (the first, even column), dout1 = pixel x+1.
--           When the second pixel of a pair arrives, the pair is loaded and
--           dout_valid goes high. It stays high until the slow domain has
--           taken the pair, which happens on the next fast edge where
--           phase = '1' (= a slow clock edge, see clk_gen). Then it is cleared,
--           so the slow domain sees each pair exactly once.
--           A pair can never be lost: the next pair needs at least two more
--           fast cycles, and there is a slow edge in every two fast cycles.
--           dout_sof comes with the pair that starts the frame, dout_eof with
--           the pair that ends it. They are cleared together with dout_valid.
--           din_sof always marks the first pixel of a pair. The row width must
--           be even, so pairs never span two rows.
--
-- kernel_mode must only change between frames (when nothing is in flight).

entity deserializer is
    generic(
        G_CHANNELS : natural := 8
    );
    port(
        clk         : in  std_logic;    -- fast clock (clk_fast)
        rst         : in  std_logic;
        kernel_mode : in  t_kernel_mode;
        phase       : in  std_logic;    -- from clk_gen

        din_valid   : in  std_logic;
        din_sof     : in  std_logic;
        din_eof     : in  std_logic;
        din         : in  t_signed_array(0 to G_CHANNELS - 1)(C_DIN_WIDTH - 1 downto 0);

        dout_valid  : out std_logic;
        dout_sof    : out std_logic;
        dout_eof    : out std_logic;
        dout0       : out t_signed_array(0 to G_CHANNELS - 1)(C_DIN_WIDTH - 1 downto 0);  -- pixel x
        dout1       : out t_signed_array(0 to G_CHANNELS - 1)(C_DIN_WIDTH - 1 downto 0)   -- pixel x+1 (3x3)
    );
end entity deserializer;

architecture rtl of deserializer is
    signal have_first : std_logic;     -- '1': first pixel of a pair is stored
    signal first      : t_signed_array(0 to G_CHANNELS - 1)(C_DIN_WIDTH - 1 downto 0);
    signal first_sof  : std_logic;
begin

    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                have_first <= '0';
                first_sof  <= '0';
                dout_valid <= '0';
                dout_sof   <= '0';
                dout_eof   <= '0';
                first      <= (others => (others => '0'));
                dout0      <= (others => (others => '0'));
                dout1      <= (others => (others => '0'));

            elsif kernel_mode = KERNEL_5X5 then
                ---------------------------------------------------------------
                -- 5x5: pass through, one pixel per cycle
                ---------------------------------------------------------------
                have_first <= '0';
                dout_valid <= din_valid;
                dout_sof   <= din_sof;
                dout_eof   <= din_eof;
                if din_valid = '1' then
                    dout0 <= din;
                end if;

            else
                ---------------------------------------------------------------
                -- 3x3: build pairs
                ---------------------------------------------------------------

                -- 1) the slow domain takes the pair on this edge: clear the flags
                --    (may be overwritten below if a new pair completes on the same edge)
                if phase = '1' then
                    dout_valid <= '0';
                    dout_sof   <= '0';
                    dout_eof   <= '0';
                end if;

                -- 2) new pixel
                if din_valid = '1' then
                    if have_first = '0' or din_sof = '1' then
                        -- first pixel of a pair: store it
                        first      <= din;
                        first_sof  <= din_sof;
                        have_first <= '1';
                    else
                        -- second pixel: the pair is complete
                        dout0      <= first;
                        dout1      <= din;
                        dout_valid <= '1';
                        dout_sof   <= first_sof;
                        dout_eof   <= din_eof;
                        have_first <= '0';
                    end if;
                end if;
            end if;
        end if;
    end process;

end architecture rtl;