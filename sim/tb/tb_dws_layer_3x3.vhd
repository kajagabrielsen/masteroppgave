library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;
library std;
use std.env.all;
use work.conv_package.all;

entity tb_dws_layer_3x3 is
end entity;

architecture sim of tb_dws_layer_3x3 is

    constant CLK_PERIOD : time := 1 ns;
    constant MAX_KERNEL_SIZE : natural := 5;
    constant C_IN_ROW_SIZE : natural := 32;
    constant C_OUT_ROW_SIZE : natural := 32;
    constant C_IN_CHANNELS : natural := 8;
    constant C_OUT_CHANNELS : natural := 16;

    ---------------------------
    -- Pauser i din_valid
    ---------------------------
    -- C_GAP_PERCENT : sannsynlighet (i %) for at det kommer en pause foer en piksel.
    --                 Sett til 0 for aa faa den gamle oppfoerselen (ingen pauser).
    -- C_MAX_GAP     : maks antall sykluser i en pause (1 .. C_MAX_GAP).
    -- C_FRAME_GAP   : antall sykluser med din_valid = '0' mellom hvert bilde.
    -- Seedene er faste, saa stimulus blir identisk for hver kjoering.
    -- Det er viktig naar du sammenligner effekt mellom designvarianter.
    constant C_GAP_PERCENT : natural  := 20;
    constant C_MAX_GAP     : positive := 4;
    constant C_FRAME_GAP   : natural  := 10;
    constant C_SEED1       : positive := 42;
    constant C_SEED2       : positive := 7;

    -- Stimulus skrives paa FALLENDE klokkeflanke, slik at inngangene er stabile
    -- en halv periode foer kretsen leser dem paa stigende flanke. Viktig i
    -- gate-level-simulering (unngaar race og hold-brudd i cellemodellene).
    -- (Inputs drives paa fallende flanke)
    signal kernel_mode : t_kernel_mode := KERNEL_3X3;

    signal clk        : std_logic := '0';
    signal rst        : std_logic := '1';

    signal din_sof    : std_logic := '0';
    signal din_eof    : std_logic := '0';
    signal din_valid  : std_logic := '0';

    signal din             : t_signed_array(0 to C_IN_CHANNELS - 1)(C_DIN_WIDTH-1 downto 0) := (others => (others => '0'));
    signal depth_weight    : t_signed_array(0 to C_IN_CHANNELS*MAX_KERNEL_SIZE*MAX_KERNEL_SIZE-1)(C_DIN_WIDTH-1 downto 0);
    signal depth_bias      : t_signed_array(0 to C_IN_CHANNELS - 1)(C_DOUT_WIDTH-1 downto 0);
    signal depth_scalar    : t_signed_array(0 to C_IN_CHANNELS - 1)(31 downto 0);
    signal point_weight    : t_2D_signed_array(0 to C_OUT_CHANNELS - 1)(0 to C_IN_CHANNELS - 1)(C_DIN_WIDTH-1 downto 0);
    signal point_bias      : t_signed_array(0 to C_OUT_CHANNELS - 1)(C_DOUT_WIDTH-1 downto 0);
    signal point_scalar    : t_signed_array(0 to C_OUT_CHANNELS - 1)(31 downto 0);

    signal dout_sof   : std_logic;
    signal dout_eof   : std_logic;
    signal dout_valid : std_logic;

    signal dout : t_signed_array(0 to 15)(C_DIN_WIDTH-1 downto 0);

    -- Referansesjekk
    constant C_NUM_FRAMES  : natural := 5;
    signal frames_checked  : natural := 0;

begin

    --------------------------
    -- DUT
    --------------------------

    dut : entity work.dws_layer(structural)
    generic map(
            G_IN_ROW_SIZE   => C_IN_ROW_SIZE,
            G_OUT_ROW_SIZE  => C_OUT_ROW_SIZE,
            G_IN_CHANNELS   => C_IN_CHANNELS,
            G_OUT_CHANNELS  => C_OUT_CHANNELS
        )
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
    -- CLOCK
    ---------------------------

    clk <= not clk after CLK_PERIOD/2;

    ---------------------------
    -- STIMULUS
    ---------------------------

    p_reset : process
    begin
        rst <= '1';
        wait for 50 ns;

        rst <= '0';

        wait;
    end process;

    p_adding_values: process
    begin

        for i in depth_weight'range loop
            depth_weight(i) <= to_signed((i mod 5) - 2,C_DIN_WIDTH);
        end loop;

        for i in depth_bias'range loop
            depth_bias(i) <= (others => '0');
        end loop;

        for i in depth_scalar'range loop
            depth_scalar(i) <= to_signed(2147483647, 32); -- ~1 in Q31
        end loop;

        for i in point_scalar'range loop
            point_scalar(i) <= to_signed(2147483647, 32); -- ~1 in Q31
        end loop;

        for out_ch in 0 to 15 loop
            for in_ch in 0 to 7 loop
                point_weight(out_ch)(in_ch) <= (others => '0');
            end loop;
        end loop;

        -- point_weight(out_ch)(in_ch): vekt fra depthwise-utgang for inngangskanal in_ch
        -- til utgangskanal out_ch. Kanal 0, 1 og 2 sendes rett gjennom (vekt 1).
        point_weight(0)(0) <= to_signed(1, C_DIN_WIDTH);
        point_weight(1)(1) <= to_signed(1, C_DIN_WIDTH);
        point_weight(2)(2) <= to_signed(1, C_DIN_WIDTH);

        point_bias <= (others => (others => '0'));

        wait;
    end process;


p_stimulus : process

    variable seed1   : positive := C_SEED1;
    variable seed2   : positive := C_SEED2;
    variable rnd     : real;
    variable gap_len : positive;

    variable n_valid : natural := 0;  -- antall sykluser med din_valid = '1'
    variable n_idle  : natural := 0;  -- antall sykluser med din_valid = '0' (inkl. mellom bilder)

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

        for row in 0 to 31 loop
            for col in 0 to 31 loop

                -- Tilfeldig pause foer denne pikselen
                uniform(seed1, seed2, rnd);
                if rnd < real(C_GAP_PERCENT) / 100.0 then
                    uniform(seed1, seed2, rnd);
                    gap_len := 1 + integer(floor(rnd * real(C_MAX_GAP)));
                    insert_gap(gap_len);
                end if;

                din_valid <= '1';

                for ch in 0 to 7 loop
                    din(ch) <= to_signed(((row*32 + col + ch) mod 127), C_DIN_WIDTH);
                end loop;

                if row = 0 and col = 0 then
                    din_sof <= '1';
                else
                    din_sof <= '0';
                end if;

                if row = 31 and col = 31 then
                    din_eof <= '1';
                else
                    din_eof <= '0';
                end if;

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

    report "STARTING 3X3 TEST (gap " & integer'image(C_GAP_PERCENT) &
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
    wait until frames_checked = C_NUM_FRAMES for 20 us;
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
    -- REFERANSEMODELL + SJEKK
    -- Regner ut forventet utgang direkte (ingen pipeline/line buffer) og
    -- sammenligner med dout for hver utgang, alle kanaler, alle bilder:
    --   depthwise : sum(nabopiksel * vekt) med null-padding, + bias, ReLU, requant
    --   pointwise : sum(dw * vekt) over inngangskanaler,     + bias, ReLU, requant
    -- requant() er samme funksjon som i conv_package (round-half-to-even,
    -- klipping til 0..127), dvs. samme som req.vhd.
    -- Utgangene leses paa fallende flanke.
    ---------------------------------------------------------------------------
    p_ref_check : process
        constant N : natural := C_IN_ROW_SIZE;
        type t_plane        is array (0 to N-1, 0 to N-1) of integer;
        type t_planes_in    is array (0 to C_IN_CHANNELS-1)  of t_plane;
        type t_planes_out   is array (0 to C_OUT_CHANNELS-1) of t_plane;
        variable img        : t_planes_in;
        variable dw         : t_planes_in;
        variable expv       : t_planes_out;
        variable rad        : natural;
        variable acc        : integer;
        variable rr, cc     : integer;
        variable p, y, x    : natural := 0;
        variable n_err      : natural := 0;
        variable n_rep      : natural := 0;
        variable n_out      : natural := 0;
        variable frame      : natural := 0;
        variable total_err  : natural := 0;
        variable got        : integer;
    begin
        wait until rst = '0';
        wait until falling_edge(clk);

        -- Inngangsbildet (likt for alle bilder, samme formel som i p_stimulus)
        for ch in 0 to C_IN_CHANNELS-1 loop
            for r in 0 to N-1 loop
                for c in 0 to N-1 loop
                    img(ch)(r, c) := (r*32 + c + ch) mod 127;
                end loop;
            end loop;
        end loop;

        if kernel_mode = KERNEL_5X5 then rad := 2; else rad := 1; end if;

        -- Depthwise
        for ch in 0 to C_IN_CHANNELS-1 loop
            for r in 0 to N-1 loop
                for c in 0 to N-1 loop
                    acc := 0;
                    for dr in -rad to rad loop
                        for dc in -rad to rad loop
                            rr := r + dr;
                            cc := c + dc;
                            if rr >= 0 and rr < N and cc >= 0 and cc < N then
                                acc := acc + img(ch)(rr, cc) *
                                       to_integer(depth_weight(ch*MAX_KERNEL_SIZE*MAX_KERNEL_SIZE +
                                                               (dr+2)*MAX_KERNEL_SIZE + (dc+2)));
                            end if;
                        end loop;
                    end loop;
                    acc := acc + to_integer(depth_bias(ch));
                    if acc < 0 then acc := 0; end if;
                    dw(ch)(r, c) := to_integer(requant(to_signed(acc, 32), depth_scalar(ch), C_DIN_WIDTH));
                end loop;
            end loop;
        end loop;

        -- Pointwise
        for o in 0 to C_OUT_CHANNELS-1 loop
            for r in 0 to N-1 loop
                for c in 0 to N-1 loop
                    acc := 0;
                    for i in 0 to C_IN_CHANNELS-1 loop
                        acc := acc + dw(i)(r, c) * to_integer(point_weight(o)(i));
                    end loop;
                    acc := acc + to_integer(point_bias(o));
                    if acc < 0 then acc := 0; end if;
                    expv(o)(r, c) := to_integer(requant(to_signed(acc, 32), point_scalar(o), C_DIN_WIDTH));
                end loop;
            end loop;
        end loop;

        report "Referansemodell klar. Eksempel: forventet dout(0) ved (10,10) = " &
               integer'image(expv(0)(10, 10));

        -- Sammenlign
        loop
            wait until falling_edge(clk);

            if dout_valid = '1' then
                y := p / N;
                x := p mod N;
                if p < N*N then
                    for o in 0 to C_OUT_CHANNELS-1 loop
                        got := to_integer(dout(o));
                        if got /= expv(o)(y, x) then
                            n_err := n_err + 1;
                            if n_rep < 5 then
                                n_rep := n_rep + 1;
                                report "  REF-AVVIK bilde " & integer'image(frame) &
                                       " utgang (" & integer'image(y) & "," & integer'image(x) &
                                       ") kanal " & integer'image(o) &
                                       ": fikk " & integer'image(got) &
                                       ", forventet " & integer'image(expv(o)(y, x));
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
                           integer'image(C_OUT_CHANNELS) & " kanaler)";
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

    --------------------------
    --MONITOR
    --------------------------

    --p_monitor : process(clk)
    --begin
    --    if rising_edge(clk) then
    --
    --        if dout_valid = '1' then
    --
    --            report "--------------------------------";
    --
    --            for ch in 0 to 15 loop
    --                report
    --                    "dout(" &
    --                    integer'image(ch) &
    --                    ") = " &
    --                    integer'image(
    --                        to_integer(dout(ch))
    --                    );
    --            end loop;
    --
    --        end if;
    --
    --    end if;
    --end process;

end architecture;