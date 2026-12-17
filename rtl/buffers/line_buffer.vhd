--mode-aware clock gating
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.conv_package.all;

entity line_buffer is
    generic(
        G_ROW_SIZE : natural := 32 --width of input image 
    );

    port(
        clk         : in std_logic;
        rst         : in std_logic;
        kernel_mode : in t_kernel_mode;
        shift_en    : in std_logic;
        din_valid   : in std_logic;
        din         : in signed(C_DIN_WIDTH - 1 downto 0);
        dout        : out t_signed_array(0 to MAX_KERNEL_SIZE*MAX_KERNEL_SIZE - 1)(C_DIN_WIDTH - 1 downto 0)
    );
end entity line_buffer;

architecture rtl of line_buffer is

    signal row_0 : t_signed_array(0 to MAX_KERNEL_SIZE -1)(C_DIN_WIDTH-1 downto 0);
    signal row : t_2D_signed_array(0 to MAX_KERNEL_SIZE -2)(0 to G_ROW_SIZE-1)(C_DIN_WIDTH-1 downto 0);


begin

    process(clk)
    begin
        if rising_edge(clk) then

            if rst = '1' then
                row_0 <= (others => (others => '0'));
                row   <= (others => (others => (others => '0')));
            end if;

            --LOAD NEW VALUE INTO BUFFER
            if din_valid = '1' then
                row_0(MAX_KERNEL_SIZE-1) <= din;
                row_0(0 to MAX_KERNEL_SIZE-2) <= row_0(1 to MAX_KERNEL_SIZE-1);

                --special case for row(0)
                row(0)(G_ROW_SIZE-1) <= row_0(0);
                row(0)(0 to G_ROW_SIZE - 2) <= row(0)(1 to G_ROW_SIZE-1);

                for r in 1 to MAX_KERNEL_SIZE-2 loop
                    -- eldste rad (r = MAX_KERNEL_SIZE-2) brukes bare i 5x5-modus
                    if r < MAX_KERNEL_SIZE-2 or kernel_mode = KERNEL_5X5 then
                        row(r)(G_ROW_SIZE-1) <= row(r-1)(0);
                        row(r)(0 to G_ROW_SIZE-2) <= row(r)(1 to G_ROW_SIZE-1);
                    end if;
                end loop;

            elsif shift_en = '1' then

            -- needed when we reach the end of the image (for padding)

                row_0(0 to MAX_KERNEL_SIZE-2) <= row_0(1 to MAX_KERNEL_SIZE-1);

                row(0)(G_ROW_SIZE-1) <= row_0(0);
                row(0)(0 to G_ROW_SIZE-2) <= row(0)(1 to G_ROW_SIZE-1);

                for r in 1 to MAX_KERNEL_SIZE-2 loop
                    -- eldste rad (r = MAX_KERNEL_SIZE-2) brukes bare i 5x5-modus
                    if r < MAX_KERNEL_SIZE-2 or kernel_mode = KERNEL_5X5 then
                        row(r)(G_ROW_SIZE-1) <= row(r-1)(0);
                        row(r)(0 to G_ROW_SIZE-2) <= row(r)(1 to G_ROW_SIZE-1);
                    end if;
                end loop;

            end if;


        end if;
    end process;

    -- output for generic kernel sizes
    -- row_0 assignment
    dout(MAX_KERNEL_SIZE * MAX_KERNEL_SIZE - MAX_KERNEL_SIZE
        to MAX_KERNEL_SIZE * MAX_KERNEL_SIZE - 1
        ) <= row_0;

    -- generate remaining rows
    gen_rows : for r in 0 to MAX_KERNEL_SIZE-2 generate
    begin
        dout(
            (MAX_KERNEL_SIZE - 2 - r) * MAX_KERNEL_SIZE
            to
            (MAX_KERNEL_SIZE - 1 - r) * MAX_KERNEL_SIZE - 1
            ) <= row(r)(0 to MAX_KERNEL_SIZE-1);
    end generate;


end architecture rtl;