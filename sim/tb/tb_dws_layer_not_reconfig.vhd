library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;
library std;
use std.env.all;
use work.conv_package.all;
use work.tb_stim_pkg.all;

-- RTL testbench for the PLAIN 3x3 dws_layer (variant 1, not reconfigurable).
--
-- Same as tb_dws_layer, but: the DUT has no kernel_mode port, the depthwise
-- weight port has 9 weights per channel (stim_depth_weight_3x3, the centre
-- 3x3 of the shared 5x5 kernels), and only 3x3 frames are run. The expected
-- output is the same ref_output(KERNEL_3X3) as for the other variants.
--
--
-- Stimulus (image, weights, bias, requant scales) and the reference model come
-- from tb_stim_pkg, so every testbench (RTL and gate level) uses exactly the
-- same values. Only the random gaps in din_valid are made here, also from
-- fixed seeds.
--
-- G_TEST selects what is run:
--   0 : 5x5 only
--   1 : 3x3 only
--   2 : mode switching: 5x5 -> 3x3 -> 5x5 -> 3x3
-- e.g.  xrun ... -top tb_dws_layer -generic "tb_dws_layer:G_TEST=>2"
--
-- The requant scales depend on the mode, so they are switched together with
-- kernel_mode (only between frames, when the pipeline is empty).

entity tb_dws_layer is
    generic(
        G_TEST : natural := 1   -- only 3x3 is supported here
    );
end entity;

architecture sim of tb_dws_layer is

    constant CLK_PERIOD : time := 1 ns;
    constant N          : natural := C_TB_N;

    ---------------------------
    -- Pauser i din_valid
    ---------------------------
    constant C_GAP_PERCENT : natural  := 20;
    constant C_MAX_GAP     : positive := 4;
    constant C_FRAME_GAP   : natural  := 10;
    constant C_SEED1       : positive := 42;
    constant C_SEED2       : positive := 7;

    constant C_FRAMES_PER_PHASE : natural := 2;

    -- Mode sequence for each test
    type t_mode_seq is array (natural range <>) of t_kernel_mode;
    function mode_seq(test : natural) return t_mode_seq is
    begin
        -- plain 3x3 design: always 3x3, whatever G_TEST is
        return (KERNEL_3X3, KERNEL_3X3);
    end function;
    constant C_SEQ : t_mode_seq := mode_seq(G_TEST);
    constant C_NUM_FRAMES : natural := C_SEQ'length * C_FRAMES_PER_PHASE;

    -- Stimulus and expected output (computed once, from tb_stim_pkg)
    constant C_IMG     : t_planes_in  := stim_image;
    constant C_DS_3X3  : t_dw_scalar  := stim_depth_scalar(KERNEL_3X3);
    constant C_DS_5X5  : t_dw_scalar  := stim_depth_scalar(KERNEL_5X5);
    constant C_PS_3X3  : t_pw_scalar  := stim_point_scalar(KERNEL_3X3);
    constant C_PS_5X5  : t_pw_scalar  := stim_point_scalar(KERNEL_5X5);
    constant C_EXP_3X3 : t_planes_out := ref_output(KERNEL_3X3);
    constant C_EXP_5X5 : t_planes_out := ref_output(KERNEL_5X5);

    signal kernel_mode : t_kernel_mode := C_SEQ(0);

    signal clk        : std_logic := '0';
    signal rst        : std_logic := '1';

    signal din_sof    : std_logic := '0';
    signal din_eof    : std_logic := '0';
    signal din_valid  : std_logic := '0';

    signal din             : t_signed_array(0 to C_TB_IN_CH - 1)(C_DIN_WIDTH-1 downto 0) := (others => (others => '0'));
    signal depth_weight    : t_signed_array(0 to C_TB_IN_CH*9 - 1)(C_DIN_WIDTH-1 downto 0)
                           := stim_depth_weight_3x3;
    signal depth_bias      : t_dw_bias   := stim_depth_bias;
    signal depth_scalar    : t_dw_scalar;
    signal point_weight    : t_pw_weight := stim_point_weight;
    signal point_bias      : t_pw_bias   := stim_point_bias;
    signal point_scalar    : t_pw_scalar;

    signal dout_sof   : std_logic;
    signal dout_eof   : std_logic;
    signal dout_valid : std_logic;

    signal dout : t_signed_array(0 to C_TB_OUT_CH - 1)(C_DIN_WIDTH-1 downto 0);

    -- Referansesjekk
    signal frames_checked  : natural := 0;
    signal total_errors    : natural := 0;

begin

    --------------------------
    -- DUT
    --------------------------

    dut : entity work.dws_layer(structural)
    generic map(
            G_IN_ROW_SIZE   => C_TB_N,
            G_OUT_ROW_SIZE  => C_TB_N,
            G_IN_CHANNELS   => C_TB_IN_CH,
            G_OUT_CHANNELS  => C_TB_OUT_CH
        )
        port map(
            rst             => rst,
            clk             => clk,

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

    -- requant scales follow the mode
    depth_scalar <= C_DS_3X3 when kernel_mode = KERNEL_3X3 else C_DS_5X5;
    point_scalar <= C_PS_3X3 when kernel_mode = KERNEL_3X3 else C_PS_5X5;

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
    variable n_sent  : natural := 0;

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
    wait until falling_edge(clk);

    for ph in C_SEQ'range loop

        -- change mode only when everything sent so far has come out
        if ph > 0 then
            if frames_checked /= n_sent then
                wait until frames_checked = n_sent for 50 us;
            end if;
            for i in 1 to 10 loop wait until falling_edge(clk); end loop;
        end if;
        kernel_mode <= C_SEQ(ph);
        for i in 1 to 4 loop wait until falling_edge(clk); end loop;

        if C_SEQ(ph) = KERNEL_3X3 then
            report "PHASE " & integer'image(ph) & ": 3X3 (slow clock f/2 inside the layer)";
        else
            report "PHASE " & integer'image(ph) & ": 5X5";
        end if;

        for frame in 1 to C_FRAMES_PER_PHASE loop
            send_frame;
            insert_gap(C_FRAME_GAP);
            n_sent := n_sent + 1;
        end loop;
    end loop;

    -- Vent til referansesjekken har sjekket alle bilder
    if frames_checked /= C_NUM_FRAMES then
        wait until frames_checked = C_NUM_FRAMES for 50 us;
    end if;
    wait for 20 ns;

    if frames_checked /= C_NUM_FRAMES then
        report "TIMEOUT: bare " & integer'image(frames_checked) & " av " &
               integer'image(C_NUM_FRAMES) & " bilder ble sjekket" severity error;
    elsif total_errors = 0 then
        report "TEST PASSED: alle " & integer'image(C_NUM_FRAMES) & " bilder riktige";
    else
        report "TEST FAILED" severity error;
    end if;

    report "VALID CYCLES: " & integer'image(n_valid) &
           ", IDLE CYCLES: " & integer'image(n_idle);

    std.env.finish;

end process;


    ---------------------------------------------------------------------------
    -- STIMULUS STATISTICS (written once at the start)
    ---------------------------------------------------------------------------
    p_stats : process
        variable zeros, sum : natural := 0;
        variable z3, c3, z5, c5 : natural := 0;
        constant NPIX : natural := C_TB_IN_CH * N * N;
        constant NOUT : natural := C_TB_OUT_CH * N * N;
    begin
        for ch in 0 to C_TB_IN_CH-1 loop
            for r in 0 to N-1 loop
                for c in 0 to N-1 loop
                    if C_IMG(ch)(r, c) = 0 then zeros := zeros + 1; end if;
                    sum := sum + C_IMG(ch)(r, c);
                end loop;
            end loop;
        end loop;
        for o in 0 to C_TB_OUT_CH-1 loop
            for r in 0 to N-1 loop
                for c in 0 to N-1 loop
                    if C_EXP_3X3(o)(r, c) = 0   then z3 := z3 + 1; end if;
                    if C_EXP_3X3(o)(r, c) = 127 then c3 := c3 + 1; end if;
                    if C_EXP_5X5(o)(r, c) = 0   then z5 := z5 + 1; end if;
                    if C_EXP_5X5(o)(r, c) = 127 then c5 := c5 + 1; end if;
                end loop;
            end loop;
        end loop;
        report "STIMULUS: input image " & integer'image(100*zeros/NPIX) & " % zeros, mean " &
               integer'image(sum/NPIX);
        report "STIMULUS: expected output 3x3: " & integer'image(100*z3/NOUT) & " % zeros, " &
               integer'image(c3) & " values at 127";
        report "STIMULUS: expected output 5x5: " & integer'image(100*z5/NOUT) & " % zeros, " &
               integer'image(c5) & " values at 127";
        wait;
    end process;


    ---------------------------------------------------------------------------
    -- REFERANSESJEKK
    -- Forventet utgang kommer fra tb_stim_pkg (begge moduser). Hvert bilde
    -- sjekkes mot modusen det ble sendt i. Utgangene leses paa fallende flanke.
    ---------------------------------------------------------------------------
    p_ref_check : process
        variable p, y, x    : natural := 0;
        variable n_err      : natural := 0;
        variable n_rep      : natural := 0;
        variable n_out      : natural := 0;
        variable frame      : natural := 0;
        variable total_err  : natural := 0;
        variable got, expv  : integer;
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
                        if kernel_mode = KERNEL_5X5 then
                            expv := C_EXP_5X5(o)(y, x);
                        else
                            expv := C_EXP_3X3(o)(y, x);
                        end if;
                        if got /= expv then
                            n_err := n_err + 1;
                            if n_rep < 5 then
                                n_rep := n_rep + 1;
                                report "  REF-AVVIK bilde " & integer'image(frame) &
                                       " utgang (" & integer'image(y) & "," & integer'image(x) &
                                       ") kanal " & integer'image(o) &
                                       ": fikk " & integer'image(got) &
                                       ", forventet " & integer'image(expv);
                            end if;
                        end if;
                    end loop;
                end if;
                p     := p + 1;
                n_out := n_out + 1;
            end if;

            if dout_eof = '1' then
                if n_err = 0 and n_out = N*N then
                    report "REF PASS bilde " & integer'image(frame) & " (" &
                           t_kernel_mode'image(kernel_mode) & ", " & integer'image(n_out) &
                           " utganger x " & integer'image(C_TB_OUT_CH) & " kanaler)";
                else
                    report "REF FAIL bilde " & integer'image(frame) & " (" &
                           t_kernel_mode'image(kernel_mode) & "): " &
                           integer'image(n_err) & " avvik, " &
                           integer'image(n_out) & " utganger" severity warning;
                    total_err := total_err + n_err + 1;
                end if;
                frame := frame + 1;
                frames_checked <= frame;
                total_errors   <= total_err;
                p := 0; n_err := 0; n_rep := 0; n_out := 0;
            end if;
        end loop;
    end process;

end architecture;