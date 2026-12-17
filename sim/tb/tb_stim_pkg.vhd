library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;
use work.conv_package.all;

-- ===========================================================================
-- tb_stim_pkg: one fixed, realistic stimulus for ALL testbenches
-- (RTL and gate level, all design variants).
--
-- Everything is generated from fixed seeds (STIM_SEED1/2), so the data is
-- exactly the same every time, in every testbench and every simulator.
-- (ieee.math_real.uniform is fully specified by the VHDL standard.)
--
-- What is generated:
--   * Input image (8 channels, 32x32): looks like activations inside a CNN
--     after ReLU. Smooth (neighbouring pixels are correlated, as in real
--     feature maps), roughly half the values are zero, the rest 1..127.
--   * Weights (depthwise 8x25, pointwise 16x8): Gaussian, most values small
--     and a few large, quantized per channel so that the largest magnitude
--     in each channel is 127 (symmetric int8, as in trained networks).
--   * Bias: small and Gaussian, relative to the size of the accumulator.
--     The same bias is used in both modes.
--   * Requant scale (Q31), one per channel and mode: mean + 3 std of the
--     positive values before requant maps to 127, so the outputs use the
--     range 0..127 well and only a small tail is clipped.
--   * Expected output, with the same arithmetic as the hardware
--     (depthwise -> bias -> ReLU -> requant -> pointwise -> bias -> ReLU ->
--     requant), using requant() from conv_package.
--
-- The image and the weights are the same in both modes. In 3x3 mode only the
-- centre 3x3 weights of each 5x5 kernel are used (index (r+1)*5 + (c+1)).
--
-- Everything is computed once, when the simulation is elaborated.
-- ===========================================================================

package tb_stim_pkg is

    -- Layer size used by all testbenches
    constant C_TB_IN_CH  : natural := 8;
    constant C_TB_OUT_CH : natural := 16;
    constant C_TB_N      : natural := 32;      -- image width = height
    constant C_TB_K      : natural := 5;       -- largest kernel
    constant C_TB_K2     : natural := C_TB_K * C_TB_K;

    -- Fixed seeds: the same data every run
    constant STIM_SEED1  : positive := 20261021;
    constant STIM_SEED2  : positive := 1337;

    -- Images: img(ch)(row, col)
    type t_plane      is array (0 to C_TB_N-1, 0 to C_TB_N-1) of integer;
    type t_planes_in  is array (0 to C_TB_IN_CH-1)  of t_plane;
    type t_planes_out is array (0 to C_TB_OUT_CH-1) of t_plane;

    -- DUT port types
    subtype t_dw_weight is t_signed_array(0 to C_TB_IN_CH*C_TB_K2-1)(C_DIN_WIDTH-1 downto 0);
    subtype t_dw_bias   is t_signed_array(0 to C_TB_IN_CH-1)(C_DOUT_WIDTH-1 downto 0);
    subtype t_dw_scalar is t_signed_array(0 to C_TB_IN_CH-1)(31 downto 0);
    subtype t_pw_weight is t_2D_signed_array(0 to C_TB_OUT_CH-1)(0 to C_TB_IN_CH-1)(C_DIN_WIDTH-1 downto 0);
    subtype t_pw_bias   is t_signed_array(0 to C_TB_OUT_CH-1)(C_DOUT_WIDTH-1 downto 0);
    subtype t_pw_scalar is t_signed_array(0 to C_TB_OUT_CH-1)(31 downto 0);

    function stim_image                              return t_planes_in;
    function stim_depth_weight                       return t_dw_weight;
    function stim_depth_bias                         return t_dw_bias;
    function stim_depth_scalar(mode : t_kernel_mode) return t_dw_scalar;
    function stim_point_weight                       return t_pw_weight;
    function stim_point_bias                         return t_pw_bias;
    function stim_point_scalar(mode : t_kernel_mode) return t_pw_scalar;
    function ref_output(mode : t_kernel_mode)        return t_planes_out;

    -- Plain 3x3 design: the centre 3x3 of each 5x5 kernel, ch*9 + r*3 + c
    function stim_depth_weight_3x3                   return t_signed_array;

end package tb_stim_pkg;


package body tb_stim_pkg is

    type t_int_vec is array (natural range <>) of integer;
    type t_pw_int  is array (0 to C_TB_OUT_CH-1, 0 to C_TB_IN_CH-1) of integer;

    type t_all is record
        img   : t_planes_in;
        dw    : t_int_vec(0 to C_TB_IN_CH*C_TB_K2-1);     -- ch*25 + r*5 + c
        pw    : t_pw_int;                                -- (out_ch, in_ch)
        dbias : t_int_vec(0 to C_TB_IN_CH-1);
        pbias : t_int_vec(0 to C_TB_OUT_CH-1);
        ds3, ds5 : t_int_vec(0 to C_TB_IN_CH-1);         -- Q31
        ps3, ps5 : t_int_vec(0 to C_TB_OUT_CH-1);        -- Q31
        exp3, exp5 : t_planes_out;
    end record;

    ---------------------------------------------------------------------------
    -- Helpers
    ---------------------------------------------------------------------------
    procedure gauss(variable s1, s2 : inout positive; variable g : out real) is
        variable u1, u2 : real;
    begin
        uniform(s1, s2, u1);
        uniform(s1, s2, u2);
        if u1 < 1.0e-12 then
            u1 := 1.0e-12;
        end if;
        g := sqrt(-2.0 * log(u1)) * cos(MATH_2_PI * u2);   -- Box-Muller
    end procedure;

    function rmax(a, b : real) return real is
    begin
        if a > b then return a; else return b; end if;
    end function;

    function clip(x, lo, hi : integer) return integer is
    begin
        if x < lo then return lo; elsif x > hi then return hi; else return x; end if;
    end function;

    -- Q31 scale so that 'top' maps to 127
    function q31_scale(top : real) return integer is
        variable q : real;
    begin
        if top < 1.0 then
            return 2147483647;
        end if;
        q := 127.0 * 2147483648.0 / top;
        if q > 2147483647.0 then
            return 2147483647;
        end if;
        return integer(floor(q));
    end function;

    -- Same rounding and clipping as req.vhd (requant() in conv_package)
    function rq(acc : integer; scalar : integer) return integer is
    begin
        return to_integer(requant(to_signed(acc, 32), to_signed(scalar, 32), C_DIN_WIDTH));
    end function;

    -- Scale from the positive values of a plane: mean + 3 std -> 127
    function scale_of(p : t_plane; bias : integer) return integer is
        variable sum, sum2, mean, sd : real := 0.0;
        variable cnt : natural := 0;
        variable a   : integer;
    begin
        for r in 0 to C_TB_N-1 loop
            for c in 0 to C_TB_N-1 loop
                a := p(r, c) + bias;
                if a > 0 then
                    sum := sum + real(a); sum2 := sum2 + real(a) * real(a); cnt := cnt + 1;
                end if;
            end loop;
        end loop;
        if cnt = 0 then
            return 2147483647;
        end if;
        mean := sum / real(cnt);
        sd   := sqrt(rmax(sum2 / real(cnt) - mean * mean, 0.0));
        return q31_scale(mean + 3.0 * sd);
    end function;

    function rms_of(p : t_plane) return real is
        variable sum2 : real := 0.0;
    begin
        for r in 0 to C_TB_N-1 loop
            for c in 0 to C_TB_N-1 loop
                sum2 := sum2 + real(p(r, c)) * real(p(r, c));
            end loop;
        end loop;
        return sqrt(sum2 / real(C_TB_N * C_TB_N));
    end function;

    -- Depthwise accumulation (zero padding), one channel
    function dw_acc(img : t_plane; w : t_int_vec; ch : natural; rad : natural) return t_plane is
        variable acc : t_plane;
        variable a, rr, cc : integer;
    begin
        for r in 0 to C_TB_N-1 loop
            for c in 0 to C_TB_N-1 loop
                a := 0;
                for dr in -rad to rad loop
                    for dc in -rad to rad loop
                        rr := r + dr; cc := c + dc;
                        if rr >= 0 and rr < C_TB_N and cc >= 0 and cc < C_TB_N then
                            a := a + img(rr, cc) * w(ch*C_TB_K2 + (dr+2)*C_TB_K + (dc+2));
                        end if;
                    end loop;
                end loop;
                acc(r, c) := a;
            end loop;
        end loop;
        return acc;
    end function;

    -- Pointwise accumulation, one output channel
    function pw_acc(dwo : t_planes_in; w : t_pw_int; o : natural) return t_plane is
        variable acc : t_plane;
        variable a   : integer;
    begin
        for r in 0 to C_TB_N-1 loop
            for c in 0 to C_TB_N-1 loop
                a := 0;
                for i in 0 to C_TB_IN_CH-1 loop
                    a := a + dwo(i)(r, c) * w(o, i);
                end loop;
                acc(r, c) := a;
            end loop;
        end loop;
        return acc;
    end function;

    -- bias + ReLU + requant of a whole plane
    function finish(acc : t_plane; bias, scalar : integer) return t_plane is
        variable p : t_plane;
        variable a : integer;
    begin
        for r in 0 to C_TB_N-1 loop
            for c in 0 to C_TB_N-1 loop
                a := acc(r, c) + bias;
                if a < 0 then a := 0; end if;
                p(r, c) := rq(a, scalar);
            end loop;
        end loop;
        return p;
    end function;

    ---------------------------------------------------------------------------
    -- The whole data set (both modes)
    ---------------------------------------------------------------------------
    function compute_all return t_all is
        variable s      : t_all;
        variable s1     : positive := STIM_SEED1;
        variable s2     : positive := STIM_SEED2;
        variable g      : real;
        type t_rplane is array (0 to C_TB_N-1, 0 to C_TB_N-1) of real;
        variable noise, sm : t_rplane;
        variable sum, sum2, mean, sd, mx, offs : real;
        variable wr     : real_vector(0 to C_TB_K2-1);
        variable pr     : real_vector(0 to C_TB_IN_CH-1);
        variable acc3, acc5 : t_planes_in;
        variable dw3, dw5   : t_planes_in;
        variable pacc3, pacc5 : t_planes_out;
        variable a, n   : integer;
        constant BMAX   : integer := 2**(C_DOUT_WIDTH-1) - 1;
    begin
        n := C_TB_N;

        -- 1) Input image: smooth random field, ReLU, 0..127 ----------------
        for ch in 0 to C_TB_IN_CH-1 loop
            for r in 0 to n-1 loop
                for c in 0 to n-1 loop
                    gauss(s1, s2, g);
                    noise(r, c) := g;
                end loop;
            end loop;
            -- two passes of a 3x3 box blur (edges clamped)
            for pass in 1 to 2 loop
                for r in 0 to n-1 loop
                    for c in 0 to n-1 loop
                        sum := 0.0;
                        for dr in -1 to 1 loop
                            for dc in -1 to 1 loop
                                sum := sum + noise(clip(r+dr, 0, n-1), clip(c+dc, 0, n-1));
                            end loop;
                        end loop;
                        sm(r, c) := sum / 9.0;
                    end loop;
                end loop;
                noise := sm;
            end loop;
            -- zero mean, unit std
            sum := 0.0; sum2 := 0.0;
            for r in 0 to n-1 loop
                for c in 0 to n-1 loop
                    sum  := sum  + sm(r, c);
                    sum2 := sum2 + sm(r, c) * sm(r, c);
                end loop;
            end loop;
            mean := sum / real(n*n);
            sd   := sqrt(sum2 / real(n*n) - mean * mean);
            -- per-channel offset: some channels sparser than others
            gauss(s1, s2, g);
            offs := 0.4 * g;
            for r in 0 to n-1 loop
                for c in 0 to n-1 loop
                    gauss(s1, s2, g);                          -- a little fine texture
                    a := integer(round(45.0 * ((sm(r, c) - mean) / sd + offs + 0.25 * g)));
                    s.img(ch)(r, c) := clip(a, 0, 127);         -- ReLU + int8 range
                end loop;
            end loop;
        end loop;

        -- 2) Depthwise weights: Gaussian, per-channel symmetric int8 ---------
        for ch in 0 to C_TB_IN_CH-1 loop
            mx := 0.0;
            for i in 0 to C_TB_K2-1 loop
                gauss(s1, s2, g);
                wr(i) := g;
                if abs(g) > mx then mx := abs(g); end if;
            end loop;
            for i in 0 to C_TB_K2-1 loop
                s.dw(ch*C_TB_K2 + i) := clip(integer(round(127.0 * wr(i) / mx)), -127, 127);
            end loop;
        end loop;

        -- 3) Pointwise weights: Gaussian, per-output-channel symmetric int8 --
        for o in 0 to C_TB_OUT_CH-1 loop
            mx := 0.0;
            for i in 0 to C_TB_IN_CH-1 loop
                gauss(s1, s2, g);
                pr(i) := g;
                if abs(g) > mx then mx := abs(g); end if;
            end loop;
            for i in 0 to C_TB_IN_CH-1 loop
                s.pw(o, i) := clip(integer(round(127.0 * pr(i) / mx)), -127, 127);
            end loop;
        end loop;

        -- 4) Depthwise, both modes --------------------------------------------
        for ch in 0 to C_TB_IN_CH-1 loop
            acc3(ch) := dw_acc(s.img(ch), s.dw, ch, 1);
            acc5(ch) := dw_acc(s.img(ch), s.dw, ch, 2);
            -- one bias for both modes, small compared to the 3x3 accumulator
            gauss(s1, s2, g);
            s.dbias(ch) := clip(integer(round(0.2 * g * rms_of(acc3(ch)))), -BMAX, BMAX);
            s.ds3(ch)   := scale_of(acc3(ch), s.dbias(ch));
            s.ds5(ch)   := scale_of(acc5(ch), s.dbias(ch));
            dw3(ch)     := finish(acc3(ch), s.dbias(ch), s.ds3(ch));
            dw5(ch)     := finish(acc5(ch), s.dbias(ch), s.ds5(ch));
        end loop;

        -- 5) Pointwise, both modes --------------------------------------------
        for o in 0 to C_TB_OUT_CH-1 loop
            pacc3(o) := pw_acc(dw3, s.pw, o);
            pacc5(o) := pw_acc(dw5, s.pw, o);
            gauss(s1, s2, g);
            s.pbias(o) := clip(integer(round(0.2 * g * rms_of(pacc3(o)))), -BMAX, BMAX);
            s.ps3(o)   := scale_of(pacc3(o), s.pbias(o));
            s.ps5(o)   := scale_of(pacc5(o), s.pbias(o));
            s.exp3(o)  := finish(pacc3(o), s.pbias(o), s.ps3(o));
            s.exp5(o)  := finish(pacc5(o), s.pbias(o), s.ps5(o));
        end loop;

        return s;
    end function;

    -- Computed once, at elaboration
    constant C_ALL : t_all := compute_all;

    ---------------------------------------------------------------------------
    -- Access functions
    ---------------------------------------------------------------------------
    function stim_image return t_planes_in is
    begin
        return C_ALL.img;
    end function;

    function stim_depth_weight return t_dw_weight is
        variable r : t_dw_weight;
    begin
        for i in r'range loop
            r(i) := to_signed(C_ALL.dw(i), C_DIN_WIDTH);
        end loop;
        return r;
    end function;

    function stim_depth_weight_3x3 return t_signed_array is
        variable r : t_signed_array(0 to C_TB_IN_CH*9-1)(C_DIN_WIDTH-1 downto 0);
    begin
        for ch in 0 to C_TB_IN_CH-1 loop
            for kr in 0 to 2 loop
                for kc in 0 to 2 loop
                    r(ch*9 + kr*3 + kc) :=
                        to_signed(C_ALL.dw(ch*C_TB_K2 + (kr+1)*C_TB_K + (kc+1)), C_DIN_WIDTH);
                end loop;
            end loop;
        end loop;
        return r;
    end function;

    function stim_depth_bias return t_dw_bias is
        variable r : t_dw_bias;
    begin
        for i in r'range loop r(i) := to_signed(C_ALL.dbias(i), C_DOUT_WIDTH); end loop;
        return r;
    end function;

    function stim_depth_scalar(mode : t_kernel_mode) return t_dw_scalar is
        variable r : t_dw_scalar;
    begin
        for i in r'range loop
            if mode = KERNEL_5X5 then
                r(i) := to_signed(C_ALL.ds5(i), 32);
            else
                r(i) := to_signed(C_ALL.ds3(i), 32);
            end if;
        end loop;
        return r;
    end function;

    function stim_point_weight return t_pw_weight is
        variable r : t_pw_weight;
    begin
        for o in 0 to C_TB_OUT_CH-1 loop
            for i in 0 to C_TB_IN_CH-1 loop
                r(o)(i) := to_signed(C_ALL.pw(o, i), C_DIN_WIDTH);
            end loop;
        end loop;
        return r;
    end function;

    function stim_point_bias return t_pw_bias is
        variable r : t_pw_bias;
    begin
        for i in r'range loop r(i) := to_signed(C_ALL.pbias(i), C_DOUT_WIDTH); end loop;
        return r;
    end function;

    function stim_point_scalar(mode : t_kernel_mode) return t_pw_scalar is
        variable r : t_pw_scalar;
    begin
        for i in r'range loop
            if mode = KERNEL_5X5 then
                r(i) := to_signed(C_ALL.ps5(i), 32);
            else
                r(i) := to_signed(C_ALL.ps3(i), 32);
            end if;
        end loop;
        return r;
    end function;

    function ref_output(mode : t_kernel_mode) return t_planes_out is
    begin
        if mode = KERNEL_5X5 then
            return C_ALL.exp5;
        else
            return C_ALL.exp3;
        end if;
    end function;

end package body tb_stim_pkg;