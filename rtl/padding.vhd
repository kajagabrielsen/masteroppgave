library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.conv_package.all;

entity padding is
    port(
        clk         : in std_logic;
        rst         : in std_logic;

        din         : in t_signed_array(0 to MAX_KERNEL_SIZE*MAX_KERNEL_SIZE - 1)(C_DIN_WIDTH - 1 downto 0); --window from the line buffer
        en          : in std_logic;
        sel         : in std_logic_vector(0 to MAX_KERNEL_SIZE*MAX_KERNEL_SIZE - 1); --'1' for indices we want padded, '0' otherwise

        dout_valid  : out std_logic;
        dout        : out  t_signed_array(0 to MAX_KERNEL_SIZE*MAX_KERNEL_SIZE - 1)(C_DIN_WIDTH - 1 downto 0) --zero-padded window
    );
end entity padding;

architecture rtl of padding is
 
begin

    process(clk) is
    begin
        if rising_edge(clk) then
            if rst = '1' then
                dout <= (others => (others => '0'));
                dout_valid <= '0';
            else
                if en = '1' then
                    dout_valid <= '1';
                    for i in 0 to MAX_KERNEL_SIZE*MAX_KERNEL_SIZE - 1 loop
                        
                        if sel(i) = '1' then
                            dout(i) <= (others => '0');
                        else
                            dout(i) <= din(i);
                        end if;
                    end loop;
                else
                    dout_valid <= '0';
                end if;

            end if;
        end if;    
    end process;

end architecture rtl;