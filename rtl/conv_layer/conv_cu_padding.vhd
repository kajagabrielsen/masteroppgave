--fixed
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.conv_package.all;

entity conv_cu_padding is
    generic (
        G_STRIDE_2     : boolean;
        G_IN_ROW_SIZE  : natural;
        G_OUT_ROW_SIZE : natural
    );
    port(
        rst : in std_logic;
        clk : in std_logic;

        din_valid           : in std_logic;
        dout_conv_valid     : in std_logic;
        din_sof             : in std_logic;
        din_eof             : in std_logic;

        shift_en            : out std_logic;

        pad_en              : out std_logic;
        pad_sel             : out std_logic_vector(0 to C_KERNEL_SIZE*C_KERNEL_SIZE - 1);

        dout_valid          : out std_logic;
        dout_sof            : out std_logic;
        dout_eof            : out std_logic
    );
end entity conv_cu_padding;

architecture rtl of conv_cu_padding is

    --WINDOW COUNT 
    signal win_x : unsigned(clog2(G_IN_ROW_SIZE - 1) downto 0);
    signal win_y : unsigned(clog2(G_IN_ROW_SIZE - 1) downto 0);
    
    --INPUT
    signal row_count    : unsigned(clog2(G_IN_ROW_SIZE) - 1 downto 0);
    signal col_count    : unsigned(clog2(G_IN_ROW_SIZE) - 1 downto 0);

    --OUTPUT 
    signal output_count : unsigned(clog2(G_OUT_ROW_SIZE*G_OUT_ROW_SIZE) - 1 downto 0);

    --FSM
    type states is (IDLE, LOAD, GENERATE_WINDOW);
    signal state : states;

    --STRIDE CONTROL

    signal frame_loading    : std_logic;
    signal active_frame     : std_logic;

begin

    process(clk) is

    begin

        if rising_edge(clk) then
            if rst = '1' then
                win_x               <= (others => '0');
                win_y               <= (others => '0');
                col_count           <= (others => '0');
                row_count           <= (others => '0');
                output_count        <= (others => '0');
                frame_loading       <= '0';
                active_frame        <= '0';
                pad_en              <= '0';
                pad_sel             <= (others => '0');
                shift_en            <= '0';
                dout_valid          <= '0';
                dout_sof            <= '0';
                dout_eof            <= '0';
                state               <= IDLE;
            else

                dout_valid          <= dout_conv_valid;

                --Padding select
                pad_sel(8) <= '1' when (win_x = G_IN_ROW_SIZE - 1  or win_y = G_IN_ROW_SIZE - 1) else '0';
                pad_sel(7) <= '1' when (win_y = G_IN_ROW_SIZE - 1) else '0';
                pad_sel(6) <= '1' when (win_x = 0 or win_y = G_IN_ROW_SIZE - 1) else '0';
                pad_sel(5) <= '1' when (win_x = G_IN_ROW_SIZE - 1) else '0';
                pad_sel(4) <= '0'; 
                pad_sel(3) <= '1' when (win_x = 0 ) else '0';
                pad_sel(2) <= '1' when (win_x = G_IN_ROW_SIZE - 1 or win_y = 0) else '0';
                pad_sel(1) <= '1' when (win_y = 0) else '0';
                pad_sel(0) <= '1' when (win_x = 0 or win_y = 0) else '0';
            
                --Check if we are loading a frame into the line buffer or not
                if din_sof = '1' then
                    frame_loading <= '1';
                elsif din_eof = '1' then
                    frame_loading <= '0';
                end if;

                if frame_loading = '1' then
                    shift_en <= '0';
                else
                    if active_frame = '1' then
                        shift_en <= '1';
                    else
                        shift_en <= '0';
                    end if;
                end if;

                --COUNT INPUT 
                if din_valid = '1' then
                    if col_count = G_IN_ROW_SIZE - 1 then
                        col_count <= (others => '0');
                        if row_count = G_IN_ROW_SIZE - 1 then
                            row_count <= (others => '0');
                        else
                            row_count <= row_count + 1;
                        end if;
                    else 
                        col_count <= col_count + 1;
                        row_count <= row_count;
                    end if;
                end if;

                --SET dout_sof
                if dout_conv_valid = '1'  and output_count = 0 then
                    dout_sof <= '1';
                else
                    dout_sof <= '0';
                end if;

                --OUTPUT COUNTER
                if dout_conv_valid = '1' then
                    if output_count = G_OUT_ROW_SIZE * G_OUT_ROW_SIZE - 1 then
                        output_count <= (others => '0');
                        dout_eof <= '1';
                    else
                        output_count <= output_count + 1;
                        dout_eof <= '0';   
                    end if;
                else 
                    output_count <= output_count;
                    dout_eof <= '0';
                end if;

                case(state) is
                    when IDLE =>
                        pad_en <= '0';
                        active_frame <= '0';

                        row_count <= (others => '0');
                        col_count <= (others => '0');

                        if din_sof = '1' then
                            state <= LOAD;
                            col_count <= col_count + 1;
                        end if;

                    when LOAD =>

                        pad_en <= '0';
                        active_frame <= '0';
                        
                        if row_count = 1 and col_count = 1 and din_valid = '1' then
                            state <= GENERATE_WINDOW;
                            active_frame <= '1';
                        end if;

                    when GENERATE_WINDOW =>

                        active_frame <= '1';

                        if G_STRIDE_2 = true then

                            if frame_loading = '1' then
                                if din_valid = '1' then

                                    if win_x(0) = '1' or win_y(0) = '1' then
                                        pad_en <= '0';
                                    else
                                        pad_en <= '1';
                                    end if;

                                else
                                    pad_en <= '0';
                                end if;
                            else
                                 if win_x(0) = '1' or win_y(0) = '1' then
                                    pad_en <= '0';
                                else
                                    pad_en <= '1';
                                end if;

                            end if;

                        else --STRIDE 1
                            if frame_loading = '1' then
                                pad_en   <= din_valid; 
                            else
                                pad_en <= '1';
                            end if;
                            
                        end if;
              
                        if frame_loading = '1' then
                           if din_valid = '1' then
                                if win_x = G_IN_ROW_SIZE - 1 then
                                    win_x <= (others => '0');
                                    if win_y = G_IN_ROW_SIZE - 1 then
                                        win_y <= (others => '0');
                                    else
                                        win_y <= win_y + 1;
                                    end if;
                                else
                                    win_x <= win_x + 1;
                                    win_y <= win_y;
                                end if;
                            end if;     
                        else
                            if win_x = G_IN_ROW_SIZE - 1 then
                                    win_x <= (others => '0');
                                    if win_y = G_IN_ROW_SIZE - 1 then
                                        win_y <= (others => '0');
                                    else
                                        win_y <= win_y + 1;
                                    end if;
                                else
                                    win_x <= win_x + 1;
                                    win_y <= win_y;
                                end if;
                        end if;

                        if win_x = G_IN_ROW_SIZE - 1  and win_y = G_IN_ROW_SIZE - 1 then
                            if frame_loading = '1' then
                                if row_count = 1 and col_count = 1 and din_valid = '1'then
                                    state <= GENERATE_WINDOW;
                                elsif din_valid = '1' then
                                    state <= LOAD;
                                    win_x <= (others => '0');
                                    win_y <= (others => '0');
                                end if;
                            else
                                state <= IDLE;

                            end if;
                        end if;    

                    when others =>
                        state <= IDLE;
                end case;
 
            end if;

        end if;
    end process;

end architecture rtl;




