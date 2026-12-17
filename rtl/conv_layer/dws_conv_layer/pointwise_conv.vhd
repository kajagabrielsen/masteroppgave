library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.conv_package.all;

--With the pointwise convolution we combine the input channels from the depthwise convolution

entity pointwise_conv is
    generic(
        G_IN_CHANNELS : natural := 8;
        G_OUT_CHANNELS : natural := 16
    );
    port(
        clk         : in std_logic;
        rst         : in std_logic;

        din_valid   : in std_logic;
        din         : in t_signed_array(0 to G_IN_CHANNELS - 1)(C_DIN_WIDTH - 1 downto 0);
        
        weight      : in t_2D_signed_array(0 to G_OUT_CHANNELS - 1)(0 to G_IN_CHANNELS - 1)(C_DIN_WIDTH - 1 downto 0);
        bias        : in t_signed_array(0 to G_OUT_CHANNELS - 1)(C_DOUT_WIDTH - 1 downto 0);
        scalar      : in t_signed_array(0 to G_OUT_CHANNELS - 1)(31 downto 0);

        dout_valid  : out std_logic;
        dout        : out t_signed_array(0 to G_OUT_CHANNELS - 1)(C_DIN_WIDTH - 1 downto 0) 
    );
end entity pointwise_conv;

architecture rtl of pointwise_conv is

constant C_BIAS_WIDTH : natural := C_DOUT_WIDTH + clog2(G_IN_CHANNELS) + 1;


signal product : t_2D_signed_array(0 to G_OUT_CHANNELS - 1)(0 to G_IN_CHANNELS - 1)(C_DIN_WIDTH*2 - 1 downto 0);
--signal product_valid : t_std_logic_vector_array(0 to G_OUT_CHANNELS - 1)(G_IN_CHANNELS - 1 downto 0);
signal product_valid : std_logic;

signal adder_out : t_signed_array(0 to G_OUT_CHANNELS - 1)(2*C_DIN_WIDTH + clog2(G_IN_CHANNELS)  - 1 downto 0);
signal adder_valid : std_logic_vector(G_OUT_CHANNELS - 1 downto 0);

signal bias_add : t_signed_array(0 to G_OUT_CHANNELS - 1)(C_BIAS_WIDTH - 1 downto 0);
signal bias_valid : std_logic;

signal req_din       : t_signed_array(0 to G_OUT_CHANNELS - 1)(31 downto 0);
signal req_din_valid : std_logic;
signal req_dout_valid : std_logic_vector(0 to G_OUT_CHANNELS - 1);

begin

    p_mul : process(clk) is
    begin
        if rising_edge(clk) then
            if rst = '1' then
                product_valid <= '0';
            else
                product_valid <= din_valid;
                if din_valid = '1' then
                    --product_valid <= '1';
                    for out_ch in 0 to G_OUT_CHANNELS - 1 loop
                        for in_ch in 0 to G_IN_CHANNELS - 1 loop
                            product(out_ch)(in_ch) <= din(in_ch) * weight(out_ch)(in_ch);
                        end loop;
                    end loop;
                end if;
            end if;
        end if;
    end process;

    gen_add : for out_ch in 0 to G_OUT_CHANNELS - 1 generate
        adder_tree : entity work.adder_tree(rtl)
            generic map(
                G_NUM_INPUTS => G_IN_CHANNELS,
                G_DIN_WIDTH => 2*C_DIN_WIDTH
            )
            port map(
                clk => clk,
                rst => rst,
                din_valid => product_valid,
                din => product(out_ch),
                dout => adder_out(out_ch),
                dout_valid => adder_valid(out_ch)
            );
    end generate;
    
    p_bias :process(clk)
    begin
        if rising_edge(clk) then

            if rst = '1' then
                bias_valid <= '0';
            else
                bias_valid <= adder_valid(0);
                if adder_valid(0) = '1' then
                    for out_ch in 0 to G_OUT_CHANNELS - 1 loop
                        bias_add(out_ch) <=  resize(adder_out(out_ch), C_BIAS_WIDTH) + resize(bias(out_ch), C_BIAS_WIDTH);
                    end loop;
                    --bias_valid <= '1';
                else 
                    --bias_valid <= '0';
                end if;
            end if;

        end if;
    end process;


    p_relu_to_req : process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                req_din_valid <= '0';
            else
                req_din_valid <= bias_valid;
                if bias_valid = '1' then
                    for out_ch in 0 to G_OUT_CHANNELS - 1 loop
                        if bias_add(out_ch) < 0 then
                            req_din(out_ch) <= (others => '0');
                        else
                            req_din(out_ch) <= resize(bias_add(out_ch), 32);
                        end if;
                    end loop;
                    --req_din_valid <= '1'; 
                end if;
            end if;
        end if;
    end process;


    gen_req : for i in 0 to G_OUT_CHANNELS-1 generate
        requant_inst : entity work.req(rtl)
        generic map (
            G_DIN_WIDTH => 32
        )
            port map(
                clk         => clk,
                rst         => rst,
                din_valid   => req_din_valid,
                din         => req_din(i),
                scalar      => scalar(i),
                dout        => dout(i),
                dout_valid  => req_dout_valid(i)
            );
    end generate gen_req;

    --dout_valid <= all_valid(req_dout_valid);
    dout_valid <= req_dout_valid(0);

end architecture rtl;


