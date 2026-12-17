library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;
library std;
use std.env.all;
use work.conv_package.all;
use work.tb_stim_pkg.all;

-- Gate-level testbench, 5x5 mode, for the synthesized dws_layer netlist.
--
-- Stimulus (image, weights, bias, requant scales) and the reference model come
-- from tb_stim_pkg, so every testbench (RTL and gate level, all design
-- variants) uses exactly the same values. The random gaps in din_valid are
-- made here from fixed seeds, the same way in every testbench.
--
-- Stimulus is written on the FALLING clock edge, so the inputs are stable
-- half a period before the circuit reads them on the rising edge. Important
-- in gate-level simulation (avoids races and hold violations in the cell
-- models).

entity tb_dws_layer_5x5 is
end entity;

architecture sim of tb_dws_layer_5x5 is

    constant CLK_PERIOD : time := 1 ns;
    constant N          : natural := C_TB_N;
    constant C_MODE     : t_kernel_mode := KERNEL_5X5;

    ---------------------------
    -- Pauser i din_valid
    ---------------------------
    constant C_GAP_PERCENT : natural  := 20;
    constant C_MAX_GAP     : positive := 4;
    constant C_FRAME_GAP   : natural  := 10;
    constant C_SEED1       : positive := 42;
    constant C_SEED2       : positive := 7;
    constant C_NUM_FRAMES  : natural  := 5;

    -- Stimulus and expected output (computed once, from tb_stim_pkg)
    constant C_IMG : t_planes_in  := stim_image;
    constant C_EXP : t_planes_out := ref_output(C_MODE);

    signal kernel_mode : t_kernel_mode := C_MODE;

    signal clk        : std_logic := '0';
    signal rst        : std_logic := '1';

    signal din_sof    : std_logic := '0';
    signal din_eof    : std_logic := '0';
    signal din_valid  : std_logic := '0';

    signal din             : t_signed_array(0 to C_TB_IN_CH - 1)(C_DIN_WIDTH-1 downto 0) := (others => (others => '0'));
    signal depth_weight    : t_dw_weight := stim_depth_weight;
    signal depth_bias      : t_dw_bias   := stim_depth_bias;
    signal depth_scalar    : t_dw_scalar := stim_depth_scalar(C_MODE);
    signal point_weight    : t_pw_weight := stim_point_weight;
    signal point_bias      : t_pw_bias   := stim_point_bias;
    signal point_scalar    : t_pw_scalar := stim_point_scalar(C_MODE);

    signal dout_sof   : std_logic;
    signal dout_eof   : std_logic;
    signal dout_valid : std_logic;

    signal dout : t_signed_array(0 to C_TB_OUT_CH - 1)(C_DIN_WIDTH-1 downto 0);

    -- Referansesjekk
    signal frames_checked  : natural := 0;

begin

    --------------------------
    -- DUT
    --------------------------

    -- Gate-level: wrapper rundt den syntetiserte netlisten
    dut : entity work.dws_layer_gate(wrap)
        port map(
            rst             => rst,
            clk             => clk,

            kernel_mode     => kernel_mode,
            din_sof         => din_sof,
            din_eof         => din_eof,
            din_valid       => din_valid,
            din             => din,
            depth_weight    => depth_weight,
            depth_bias      => depth_bias,
            depth_scalar    => depth_scalar,
            point_weight    => point_weight,
            point_bias      => point_bias,
            point_scalar    => point_scalar,

            dout_sof        => dout_sof,
            dout_eof        => dout_eof,
            dout_valid      => dout_valid,
            dout            => dout
        );

    ---------------------------
    -- CLOCK AND RESET
    ---------------------------

    clk <= not clk after CLK_PERIOD/2;

    p_reset : process
    begin
        rst <= '1';
        wait for 50 ns;
        rst <= '0';
        wait;
    end process;

    ---------------------------
    -- STIMULUS
    ---------------------------

p_stimulus : process

    variable seed1   : positive := C_SEED1;
    variable seed2   : positive := C_SEED2;
    variable rnd     : real;
    variable gap_len : positive;

    variable n_valid : natural := 0;
    variable n_idle  : natural := 0;

    -- din_valid lav i n sykluser. din holder forrige verdi (endres ikke).
    procedure insert_gap(n : natural) is
    begin
        din_valid <= '0';
        din_sof   <= '0';
        din_eof   <= '0';
        for i in 1 to n loop
            wait until falling_edge(clk);
        end loop;
        n_idle := n_idle + n;
    end procedure;

    procedure send_frame is
    begin
        for row in 0 to N-1 loop
            for col in 0 to N-1 loop

                -- Tilfeldig pause foer denne pikselen
                uniform(seed1, seed2, rnd);
                if rnd < real(C_GAP_PERCENT) / 100.0 then
                    uniform(seed1, seed2, rnd);
                    gap_len := 1 + integer(floor(rnd * real(C_MAX_GAP)));
                    insert_gap(gap_len);
                end if;

                din_valid <= '1';
                for ch in 0 to C_TB_IN_CH-1 loop
                    din(ch) <= to_signed(C_IMG(ch)(row, col), C_DIN_WIDTH);
                end loop;

                if row = 0 and col = 0 then din_sof <= '1'; else din_sof <= '0'; end if;
                if row = N-1 and col = N-1 then din_eof <= '1'; else din_eof <= '0'; end if;

                wait until falling_edge(clk);
                n_valid := n_valid + 1;

            end loop;
        end loop;

        din_valid <= '0';
        din_sof   <= '0';
        din_eof   <= '0';
    end procedure;

begin

    wait until rst = '0';

    report "STARTING 5x5 GATE-LEVEL TEST (gap " & integer'image(C_GAP_PERCENT) &
           " %, max gap " & integer'image(C_MAX_GAP) & " cycles)";

    for frame in 0 to C_NUM_FRAMES - 1 loop
        send_frame;
        insert_gap(C_FRAME_GAP);
    end loop;

    wait until falling_edge(clk);

    din_valid <= '0';
    din_sof   <= '0';
    din_eof   <= '0';

    -- Vent til referansesjekken har sjekket alle bilder (maks 20 us)
    if frames_checked /= C_NUM_FRAMES then
        wait until frames_checked = C_NUM_FRAMES for 20 us;
    end if;
    if frames_checked /= C_NUM_FRAMES then
        report "TIMEOUT: bare " & integer'image(frames_checked) & " av " &
               integer'image(C_NUM_FRAMES) & " bilder ble sjekket" severity warning;
    end if;
    wait for 20 ns;

    report "VALID CYCLES: " & integer'image(n_valid) &
           ", IDLE CYCLES: " & integer'image(n_idle) &
           ", VALID DUTY: " &
           integer'image((100 * n_valid) / (n_valid + n_idle)) & " %";

    report "TEST FINISHED";

    std.env.finish;

end process;


    ---------------------------------------------------------------------------
    -- REFERANSESJEKK
    -- Forventet utgang kommer fra tb_stim_pkg. Utgangene leses paa fallende flanke.
    ---------------------------------------------------------------------------
    p_ref_check : process
        variable p, y, x    : natural := 0;
        variable n_err      : natural := 0;
        variable n_rep      : natural := 0;
        variable n_out      : natural := 0;
        variable frame      : natural := 0;
        variable total_err  : natural := 0;
        variable got        : integer;
    begin
        wait until rst = '0';

        loop
            wait until falling_edge(clk);

            if dout_valid = '1' then
                y := p / N;
                x := p mod N;
                if p < N*N then
                    for o in 0 to C_TB_OUT_CH-1 loop
                        got := to_integer(dout(o));
                        if got /= C_EXP(o)(y, x) then
                            n_err := n_err + 1;
                            if n_rep < 5 then
                                n_rep := n_rep + 1;
                                report "  REF-AVVIK bilde " & integer'image(frame) &
                                       " utgang (" & integer'image(y) & "," & integer'image(x) &
                                       ") kanal " & integer'image(o) &
                                       ": fikk " & integer'image(got) &
                                       ", forventet " & integer'image(C_EXP(o)(y, x));
                            end if;
                        end if;
                    end loop;
                end if;
                p     := p + 1;
                n_out := n_out + 1;
            end if;

            if dout_eof = '1' then
                if n_err = 0 and n_out = N*N then
                    report "REF PASS bilde " & integer'image(frame) &
                           " (" & integer'image(n_out) & " utganger x " &
                           integer'image(C_TB_OUT_CH) & " kanaler)";
                else
                    report "REF FAIL bilde " & integer'image(frame) & ": " &
                           integer'image(n_err) & " avvik, " &
                           integer'image(n_out) & " utganger" severity warning;
                    total_err := total_err + n_err + 1;
                end if;
                frame := frame + 1;
                frames_checked <= frame;
                p := 0; n_err := 0; n_rep := 0; n_out := 0;

                if frame = C_NUM_FRAMES then
                    if total_err = 0 then
                        report "REFERANSESJEKK OK: alle " & integer'image(C_NUM_FRAMES) & " bilder riktige";
                    else
                        report "REFERANSESJEKK FEILET" severity warning;
                    end if;
                    wait;
                end if;
            end if;
        end loop;
    end process;

end architecture;