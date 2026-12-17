-- acc mac with operand isolation not parallel
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.conv_package.all;

entity acc_mac is 
    port(
        clk : in std_logic;
        rst : in std_logic;

        kernel_mode : in t_kernel_mode;
        din_valid : in std_logic;
        din_act : in t_signed_array(0 to MAX_KERNEL_SIZE*MAX_KERNEL_SIZE - 1)(C_DIN_WIDTH - 1 downto 0);
        din_weight : in t_signed_array(0 to MAX_KERNEL_SIZE*MAX_KERNEL_SIZE - 1)(C_WEIGHT_WIDTH - 1 downto 0);

        dout_valid : out std_logic;
        dout : out signed(C_DOUT_WIDTH - 1 downto 0)
    );

end entity acc_mac; 

architecture rtl of acc_mac is 
    signal product_valid    : std_logic;
    signal product          : t_signed_array(0 to MAX_KERNEL_SIZE*MAX_KERNEL_SIZE - 1)(C_DIN_WIDTH + C_WEIGHT_WIDTH - 1 downto 0);
    signal product_reg      : t_signed_array(0 to MAX_KERNEL_SIZE*MAX_KERNEL_SIZE - 1)(C_DIN_WIDTH + C_WEIGHT_WIDTH - 1 downto 0);
    signal act_iso    : t_signed_array(0 to MAX_KERNEL_SIZE*MAX_KERNEL_SIZE - 1)(C_DIN_WIDTH - 1 downto 0);
    signal weight_iso : t_signed_array(0 to MAX_KERNEL_SIZE*MAX_KERNEL_SIZE - 1)(C_WEIGHT_WIDTH - 1 downto 0);

begin
--MUX that sets the outer values to 0 when kernel size is 3 and does the multiplication
gen_iso_r : for r in 0 to MAX_KERNEL_SIZE-1 generate
    gen_iso_c : for c in 0 to MAX_KERNEL_SIZE-1 generate
        constant IDX     : integer := r*MAX_KERNEL_SIZE + c;
        constant OFS     : integer := (MAX_KERNEL_SIZE - 3) / 2;
        constant IS_CORE : boolean := r >= OFS and r < OFS + 3 and
                                      c >= OFS and c < OFS + 3;
        signal tap_en    : std_logic;
    begin
        tap_en <= '1' when kernel_mode = KERNEL_5X5 or IS_CORE else '0';

        act_iso(IDX)    <= din_act(IDX)    when tap_en = '1' else (others => '0');
        weight_iso(IDX) <= din_weight(IDX) when tap_en = '1' else (others => '0');

        product(IDX) <= act_iso(IDX) * weight_iso(IDX);
    end generate;
end generate;

p_multiply: process(clk)
    begin
        if rising_edge(clk) then

            product_valid <= din_valid;
            
            if din_valid = '1' then
                product_reg <= product;
            end if; 

            if rst = '1' then
                product_valid <= '0';
            end if;

        end if;
    end process;
 
accumulate :    entity work.csa(rtl) 
                generic map(
                            G_DIN_WIDTH     => C_DIN_WIDTH + C_WEIGHT_WIDTH,
                            G_DOUT_WIDTH    => C_DOUT_WIDTH
                    )

                    port map(
                            clk         => clk,
                            rst         => rst,
                            din_valid   => product_valid, 
                            din         => product_reg,
                            dout_valid  => dout_valid,
                            dout        => dout
                    );

end architecture rtl;    