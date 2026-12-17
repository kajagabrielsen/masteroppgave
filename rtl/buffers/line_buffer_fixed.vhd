--line buffer fixed, 3x3 kernel
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.conv_package.all;

entity line_buffer is
    generic(
        G_ROW_SIZE : natural
    );

    port(
        clk         : in std_logic;
        rst         : in std_logic;
        shift_en    : in std_logic;
        din_valid   : in std_logic;
        din         : in signed(C_DIN_WIDTH - 1 downto 0);
        dout        : out t_signed_array(0 to C_KERNEL_SIZE*C_KERNEL_SIZE - 1)(C_DIN_WIDTH - 1 downto 0)
    );
end entity line_buffer;

architecture rtl of line_buffer is

    signal row_0  : t_signed_array(0 to C_KERNEL_SIZE - 1)(C_DIN_WIDTH - 1 downto 0);
    signal row_1  : t_signed_array(0 to G_ROW_SIZE - 1)(C_DIN_WIDTH - 1 downto 0);
    signal row_2  : t_signed_array(0 to G_ROW_SIZE - 1)(C_DIN_WIDTH - 1 downto 0);

begin

    process(clk)
    begin
        if rising_edge(clk) then
            
            --LOAD NEW VALUE INTO BUFFER
            if din_valid = '1' then
                row_0(2) <= din;
                row_0(0 to 1) <= row_0(1 to 2);

                row_1(row_1'high) <= row_0(0);
                row_1(0 to row_1'high - 1) <= row_1(1 to row_1'high);

                row_2(row_1'high) <= row_1(0);
                row_2(0 to row_1'high - 1) <= row_2(1 to row_1'high);
            elsif shift_en = '1' then
                row_0(0 to 1) <= row_0(1 to 2);

                row_1(row_1'high) <= row_0(0);
                row_1(0 to row_1'high - 1) <= row_1(1 to row_1'high);

                row_2(row_1'high) <= row_1(0);
                row_2(0 to row_1'high - 1) <= row_2(1 to row_1'high);
            else
                row_0 <= row_0;
                row_1 <= row_1;
                row_2 <= row_2;
            end if; 

            if rst = '1' then
                row_0 <= (others => (others => '0'));
                row_1 <= (others => (others => '0'));
                row_2 <= (others => (others => '0'));
            end if; 
            
        end if;
    end process;

    dout(6 to 8) <= row_0;
    dout(3 to 5) <= row_1(0 to 2);
    dout(0 to 2) <= row_2(0 to 2);


end architecture rtl;