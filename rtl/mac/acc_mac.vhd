--baseline WITH mode aware clock gating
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
    signal product_masked   : t_signed_array(0 to MAX_KERNEL_SIZE*MAX_KERNEL_SIZE - 1)(C_DIN_WIDTH + C_WEIGHT_WIDTH - 1 downto 0);
begin

--Multiply with kernel
gen_mul : for i in 0 to MAX_KERNEL_SIZE*MAX_KERNEL_SIZE - 1 generate
        product(i) <= din_act(i) * din_weight(i);
end generate;

gen_mask_r : for r in 0 to MAX_KERNEL_SIZE-1 generate
    gen_mask_c : for c in 0 to MAX_KERNEL_SIZE-1 generate

        constant IDX : integer := r*MAX_KERNEL_SIZE + c;

    begin

        product_masked(IDX) <= product_reg(IDX)
            when (
                kernel_mode = KERNEL_5X5
                or --keeping only the middle values if kernel_mode = KERNEL_3X3
                (r >= 1 and r <= 3 and
                 c >= 1 and c <= 3)
            )
            else (others => '0');

    end generate gen_mask_c;
end generate gen_mask_r;

p_multiply: process(clk)
    begin
        if rising_edge(clk) then

            product_valid <= din_valid;
            
            for r in 0 to MAX_KERNEL_SIZE-1 loop
                for c in 0 to MAX_KERNEL_SIZE-1 loop
                    -- outer registers only load in 5x5 mode (clock gated in 3x3)
                    if din_valid = '1' and (kernel_mode = KERNEL_5X5 or
                       (r >= 1 and r <= 3 and c >= 1 and c <= 3)) then
                        product_reg(r*MAX_KERNEL_SIZE + c) <= product(r*MAX_KERNEL_SIZE + c);
                    end if;
                end loop;
            end loop;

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
                            din         => product_masked,
                            dout_valid  => dout_valid,
                            dout        => dout
                    );

end architecture rtl;