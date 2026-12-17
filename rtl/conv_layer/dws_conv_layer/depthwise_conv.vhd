--baseline
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.conv_package.all;

--For the depthwise convolution, each input channel has its own set of filter weights

entity depthwise_conv is
    generic(
        G_CHANNELS   : natural := 8
    );

    port(
        clk         : in std_logic;
        rst         : in std_logic;

        kernel_mode : in t_kernel_mode;
        din_valid   : in std_logic;
        din         : in t_2D_signed_array(0 to G_CHANNELS - 1)(0 to MAX_KERNEL_SIZE*MAX_KERNEL_SIZE - 1)(C_DIN_WIDTH - 1 downto 0); 
        
        weight      : in t_signed_array(0 to G_CHANNELS*MAX_KERNEL_SIZE*MAX_KERNEL_SIZE - 1)(C_DIN_WIDTH - 1 downto 0);
        bias        : in t_signed_array(0 to G_CHANNELS - 1)(C_DOUT_WIDTH - 1 downto 0);
        scalar      : in t_signed_array(0 to G_CHANNELS - 1)(31 downto 0);

        dout_valid  : out std_logic;
        dout        : out t_signed_array(0 to G_CHANNELS - 1)(C_DIN_WIDTH - 1 downto 0) 
    );
end entity depthwise_conv;

architecture rtl of depthwise_conv is

    constant C_BIAS_WIDTH : natural := C_DOUT_WIDTH + clog2(G_CHANNELS) + 1;

    signal mac_din          : t_2D_signed_array(0 to G_CHANNELS - 1)(0 to MAX_KERNEL_SIZE*MAX_KERNEL_SIZE - 1)(C_DIN_WIDTH - 1 downto 0);
    signal mac_valid        : std_logic_vector(G_CHANNELS - 1 downto 0);
    signal mac_dout         : t_signed_array(0 to G_CHANNELS - 1)(C_DOUT_WIDTH - 1 downto 0); 
    signal mac_all_valid    : std_logic;

    signal bias_valid       : std_logic;
    signal bias_dout        : t_signed_array(0 to G_CHANNELS - 1)(C_BIAS_WIDTH - 1 downto 0);    

    signal req_din          : t_signed_array(0 to G_CHANNELS - 1)(31 downto 0);
    signal req_din_valid    : std_logic;
    signal req_dout_valid   : std_logic_vector(0 to G_CHANNELS - 1);


begin

    gen_mac_units: for i in 0 to G_CHANNELS - 1 generate        --does one convolution for each channel
        mac : entity work.acc_mac(rtl)
            port map(
                clk => clk,
                rst => rst,
                kernel_mode => kernel_mode,
                din_valid => din_valid,
                din_act => din(i),
                din_weight => weight(i*MAX_KERNEL_SIZE*MAX_KERNEL_SIZE to (i+1)*MAX_KERNEL_SIZE*MAX_KERNEL_SIZE - 1),
                dout_valid => mac_valid(i),
                dout => mac_dout(i)         --so this is 8 mac results (a mac result is just a number), one for each channel
            );


    end generate;

    p_bias :process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                bias_valid <= '0';
            else
                bias_valid <= mac_valid(0);
                if mac_valid(0) = '1' then
                    for out_ch in 0 to G_CHANNELS - 1 loop
                        bias_dout(out_ch) <=  resize(mac_dout(out_ch), C_BIAS_WIDTH) + resize(bias(out_ch), C_BIAS_WIDTH);
                    end loop;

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
                    for out_ch in 0 to G_CHANNELS - 1 loop
                        if bias_dout(out_ch) < 0 then
                            req_din(out_ch) <= (others => '0');
                        else
                            req_din(out_ch) <= resize(bias_dout(out_ch), 32);
                        end if;
                    end loop;
                end if;
            end if;
        end if;
    end process;

    gen_req : for i in 0 to G_CHANNELS-1 generate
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