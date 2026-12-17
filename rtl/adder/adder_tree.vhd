library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.conv_package.all;


entity adder_tree is
    generic(
        G_NUM_INPUTS    : natural := 8;          --Must be a power of two
        G_DIN_WIDTH     : natural := 20
    );

    port(
        clk         : in std_logic;
        rst         : in std_logic;

        din_valid   : in std_logic;
        din         : in t_signed_array(0 to G_NUM_INPUTS - 1)(G_DIN_WIDTH - 1 downto 0);

        dout        : out signed(G_DIN_WIDTH + clog2(G_NUM_INPUTS) - 1 downto 0);
        dout_valid  : out std_logic
        
    );
end entity adder_tree;

architecture rtl of adder_tree is
    --CONSTANTS
    constant STAGES : natural := clog2(G_NUM_INPUTS);

    --SIGNALS
    signal valid_reg : std_logic_vector(clog2(G_NUM_INPUTS) downto 0);
    signal stage_sums : t_2D_signed_array(0 to STAGES)(0 to G_NUM_INPUTS - 1)(G_DIN_WIDTH + clog2(G_NUM_INPUTS) - 1 downto 0);

begin

    --SET INPUTS
    gen_stage0 : for i in 0 to G_NUM_INPUTS - 1 generate
    begin
        stage_sums(0)(i)(G_DIN_WIDTH - 1 downto 0) <= din(i);
    end generate;

    valid_reg(0) <= din_valid;

    

    ADDER_TREE : for i in 1 to STAGES generate
        constant num_adders  : natural := G_NUM_INPUTS / (2**i);
        constant stage_width : natural := G_DIN_WIDTH + i;
    begin
        P_SUM : process(clk)
        begin
            if rising_edge(clk) then

                valid_reg(i) <= valid_reg(i-1);

                if valid_reg(i-1) = '1' then
                    for j in 0 to num_adders - 1 loop
                        stage_sums(i)(j)(stage_width - 1 downto 0) <= resize(stage_sums(i-1)(2*j)(stage_width - 2 downto 0), stage_width) + resize(stage_sums(i-1)(2*j + 1)(stage_width - 2 downto 0), stage_width) ;
                    end loop;
                end if;

                if rst = '1' then
                    valid_reg(i)   <= '0';
                end if;
            end if;
        end process P_SUM;
    
    end generate;

    process(clk)
    begin 
        if rising_edge(clk) then 
            if rst = '1' then 
                dout_valid <= '0'; 
            else 
                --SET OUTPUTS
                dout_valid  <= valid_reg(valid_reg'high);
                dout        <= stage_sums(stage_sums'high)(0);
            end if; 
        end if; 
    end process; 
    

end architecture rtl;