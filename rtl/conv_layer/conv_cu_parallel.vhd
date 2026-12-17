--parallel
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.conv_package.all;

-- Control unit for the line buffer and the window/padding control.
--
-- 5x5 mode: unchanged. One pixel per din_valid, the window moves one column per step.
--
-- 3x3 mode: one pixel PAIR per din_valid (pixel x and x+1, x even), the line
--           buffer shifts two columns per step, and each step gives two windows.
--           * col_count and win_x step by 2.
--           * win_x is the centre of window A (pixel x, always even).
--             After a pair is shifted in, window A is centred in column 1 of the
--             5x5 window (not column 2), so pad_sel uses a column offset of +1.
--             pad_sel then covers both windows: A (cols 0-2) and B (cols 1-3).
--           * G_IN_ROW_SIZE must be even.
--
-- Two clocks (same names as in depthwise_conv):
--   clk_mac : control, same clock as the line buffer and acc_mac (clk_slow from clk_gen)
--   clk     : output side, counts the results after the serializer (clk_fast from clk_gen)
-- In 5x5 mode both run at the same frequency.
--
-- kernel_mode must only change when the unit is idle (between layers).

entity conv_cu is
    generic (
        G_IN_ROW_SIZE  : natural := 32;
        G_OUT_ROW_SIZE : natural := 32
    );
    port(
        rst : in std_logic;
        clk_mac : in std_logic; -- control: same clock as line buffer and acc_mac (slow domain)
        clk     : in std_logic; -- output side (fast domain)

        kernel_mode         : in t_kernel_mode;

        din_valid           : in std_logic;
        dout_conv_valid     : in std_logic;
        din_sof             : in std_logic;
        din_eof             : in std_logic;

        shift_en            : out std_logic;

        pad_en              : out std_logic;
        pad_sel             : out std_logic_vector(0 to MAX_KERNEL_SIZE*MAX_KERNEL_SIZE - 1);

        dout_valid          : out std_logic;
        dout_sof            : out std_logic;
        dout_eof            : out std_logic
    );
end entity conv_cu;

architecture rtl of conv_cu is

    --WINDOW COUNT
    signal win_x : unsigned(clog2(G_IN_ROW_SIZE) - 1 downto 0);
    signal win_y : unsigned(clog2(G_IN_ROW_SIZE) - 1 downto 0);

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

    --PADDING
    constant PAD : integer := (MAX_KERNEL_SIZE-1)/2; --conv_cu always pads for the biggest kernel


begin

    ---------------------------------------------------------------------------
    -- CONTROL (slow domain in 3x3 mode)
    ---------------------------------------------------------------------------
    process(clk_mac) is

    variable neighbor_x : integer;
    variable neighbor_y : integer;
    variable idx : integer;
    variable step  : natural;   -- pixels per step: 1 (5x5) or 2 (3x3)
    variable x_off : integer;   -- 0 (5x5) or 1 (3x3): window A centre is in col 1

    begin

        if rising_edge(clk_mac) then

            if kernel_mode = KERNEL_3X3 then
                step  := 2;
                x_off := 1;
            else
                step  := 1;
                x_off := 0;
            end if;

            if rst = '1' then
                win_x               <= (others => '0');
                win_y               <= (others => '0');
                col_count           <= (others => '0');
                row_count           <= (others => '0');
                frame_loading       <= '0';
                active_frame        <= '0';
                pad_en              <= '0';
                pad_sel             <= (others => '0');
                shift_en            <= '0';
                state               <= IDLE;
            else

                --Padding select

                for r in 0 to MAX_KERNEL_SIZE-1 loop
                    for c in 0 to MAX_KERNEL_SIZE-1 loop

                        -- image position of this window element
                        -- (5x5: win_x is in col 2, 3x3: win_x is in col 1)
                        neighbor_x := to_integer(win_x) + (c - PAD) + x_off;
                        neighbor_y := to_integer(win_y) + (r - PAD);

                        -- index in flattened window
                        idx := r*MAX_KERNEL_SIZE + c;

                        if (neighbor_x < 0) or
                        (neighbor_x >= G_IN_ROW_SIZE) or
                        (neighbor_y < 0) or
                        (neighbor_y >= G_IN_ROW_SIZE) then

                            pad_sel(idx) <= '1';

                        else

                            pad_sel(idx) <= '0';

                        end if;

                    end loop;

                end loop;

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

                --COUNT INPUT (pixels in 5x5 mode, pixel pairs in 3x3 mode)
                if din_valid = '1' then
                    if col_count = G_IN_ROW_SIZE - step then
                        col_count <= (others => '0');
                        if row_count = G_IN_ROW_SIZE - 1 then
                            row_count <= (others => '0');
                        else
                            row_count <= row_count + 1;
                        end if;
                    else
                        col_count <= col_count + step;
                        row_count <= row_count;
                    end if;
                end if;

                case(state) is
                    when IDLE =>
                        pad_en <= '0';
                        active_frame <= '0';

                        row_count <= (others => '0');
                        col_count <= (others => '0');

                        if din_sof = '1' then
                            state <= LOAD;
                            col_count <= col_count + step;
                        end if;

                    when LOAD =>

                        pad_en <= '0';
                        active_frame <= '0';

                        if row_count = PAD and col_count = PAD and din_valid = '1' then
                            state <= GENERATE_WINDOW;
                            active_frame <= '1';
                        end if;

                    when GENERATE_WINDOW =>

                        active_frame <= '1';
                    
                        if frame_loading = '1' then
                            pad_en   <= din_valid;
                        else
                            pad_en <= '1';
                        end if;

             

                        if frame_loading = '0' or din_valid = '1' then
                            if win_x = G_IN_ROW_SIZE - step then
                                win_x <= (others => '0');
                                if win_y = G_IN_ROW_SIZE - 1 then
                                    win_y <= (others => '0');
                                else
                                    win_y <= win_y + 1;
                                end if;
                            else
                                win_x <= win_x + step;
                                win_y <= win_y;
                            end if;
                        end if;

                        if win_x = G_IN_ROW_SIZE - step  and win_y = G_IN_ROW_SIZE - 1 then
                            if frame_loading = '1' then
                                if row_count = PAD and col_count = PAD and din_valid = '1' then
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

    ---------------------------------------------------------------------------
    -- OUTPUT SIDE (fast domain): counts the results after the serializer
    ---------------------------------------------------------------------------
    process(clk) is
    begin
        if rising_edge(clk) then
            if rst = '1' then
                output_count        <= (others => '0');
                dout_valid          <= '0';
                dout_sof            <= '0';
                dout_eof            <= '0';
            else

                dout_valid          <= dout_conv_valid;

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

            end if;
        end if;
    end process;

end architecture rtl;