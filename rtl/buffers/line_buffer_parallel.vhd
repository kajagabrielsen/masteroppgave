library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.conv_package.all;

-- Line buffer that delivers a 5x5 window.
--
-- 5x5 mode: one new pixel per cycle (din), the window moves one column per cycle.
--
-- 3x3 mode: two new pixels per cycle (din = pixel x, din1 = pixel x+1),
--           the window moves two columns per cycle.


entity line_buffer is
    generic(
        G_ROW_SIZE : natural := 32 --width of input image (must be even for 3x3 mode)
    );

    port(
        clk         : in std_logic;
        rst         : in std_logic;
        kernel_mode : in t_kernel_mode;
        shift_en    : in std_logic;
        din_valid   : in std_logic;
        din         : in signed(C_DIN_WIDTH - 1 downto 0);   -- pixel x   (both modes)
        din1        : in signed(C_DIN_WIDTH - 1 downto 0);   -- pixel x+1 (3x3 mode only)
        dout        : out t_signed_array(0 to MAX_KERNEL_SIZE*MAX_KERNEL_SIZE - 1)(C_DIN_WIDTH - 1 downto 0)
    );
end entity line_buffer;

architecture rtl of line_buffer is

    constant K : natural := MAX_KERNEL_SIZE;

    signal row_0 : t_signed_array(0 to K - 1)(C_DIN_WIDTH-1 downto 0);
    signal row   : t_2D_signed_array(0 to K - 2)(0 to G_ROW_SIZE-1)(C_DIN_WIDTH-1 downto 0);

begin

    process(clk)
        variable new0, new1 : signed(C_DIN_WIDTH - 1 downto 0);
    begin
        if rising_edge(clk) then

            if rst = '1' then
                row_0 <= (others => (others => '0'));
                row   <= (others => (others => (others => '0')));
            end if;

            -- Values that enter the buffer:
            --   din_valid: the new pixel(s)
            --   shift_en : no new pixel, the newest position keeps its value
            if din_valid = '1' then
                new0 := din;
                new1 := din1;
            else
                new0 := row_0(K-1);
                new1 := row_0(K-1);
            end if;

            if din_valid = '1' or shift_en = '1' then

                if kernel_mode = KERNEL_3X3 then
                    -- DOUBLE SHIFT: every element moves two places
                    row_0(0 to K-3) <= row_0(2 to K-1);
                    row_0(K-2)      <= new0;
                    row_0(K-1)      <= new1;

                    row(0)(0 to G_ROW_SIZE-3) <= row(0)(2 to G_ROW_SIZE-1);
                    row(0)(G_ROW_SIZE-2)      <= row_0(0);
                    row(0)(G_ROW_SIZE-1)      <= row_0(1);

                    for r in 1 to K-2 loop
                        row(r)(0 to G_ROW_SIZE-3) <= row(r)(2 to G_ROW_SIZE-1);
                        row(r)(G_ROW_SIZE-2)      <= row(r-1)(0);
                        row(r)(G_ROW_SIZE-1)      <= row(r-1)(1);
                    end loop;

                else
                    -- SINGLE SHIFT
                    row_0(0 to K-2) <= row_0(1 to K-1);
                    row_0(K-1)      <= new0;

                    row(0)(0 to G_ROW_SIZE-2) <= row(0)(1 to G_ROW_SIZE-1);
                    row(0)(G_ROW_SIZE-1)      <= row_0(0);

                    for r in 1 to K-2 loop
                        row(r)(0 to G_ROW_SIZE-2) <= row(r)(1 to G_ROW_SIZE-1);
                        row(r)(G_ROW_SIZE-1)      <= row(r-1)(0);
                    end loop;
                end if;

            end if;

        end if;
    end process;


    -- output for generic kernel sizes
    -- row_0 assignment
    dout(K * K - K to K * K - 1) <= row_0;

    -- generate remaining rows
    gen_rows : for r in 0 to K-2 generate
    begin
        dout((K - 2 - r) * K to (K - 1 - r) * K - 1) <= row(r)(0 to K-1);
    end generate;


end architecture rtl;