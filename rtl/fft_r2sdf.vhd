-- fft_r2sdf.vhd - top level of the radix-2 DIF single-path delay feedback FFT core.
--
-- 1 complex sample per clock (clock enable = in_valid), frames of N = 2**LOG2N samples
-- back to back, output X[k] / N in BIT-REVERSED order (out_k = k of the sample on
-- out_re/out_im).  Input Q1.15 (16 bit), output Q2.16 (18 bit).
--
-- Stage s (1..LOG2N) has D = N / 2**s and latency D + 4 enabled clocks; its phase is
-- c_s = (n - O_s) mod 2*D with O_1 = 0, O_(s+1) = O_s + D_s + 4.  Total latency
-- L = O_(LOG2N+1) = (N - 1) + 4 * LOG2N enabled clocks.
-- out_valid is in_valid (not drain) delayed by L enabled clocks and is high for one
-- clock per sample (held output cycles with ce = '0' are not valid), out_sof marks position 0.
-- Operation: stream samples with in_valid, pulse flush after the last sample (or together with
-- it), and keep the clock running while the core drains (L clocks, in_valid ignored); see
-- fft_ctrl.  A flush in the middle of a frame zero-pads that frame to N samples (all N outputs
-- valid).  A reset in the middle of a frame discards it (no output from it appears).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.fft_pkg.all;

entity fft_r2sdf is
  generic (
    LOG2N    : natural range 3 to 10 := 8;
    RND_MODE : rnd_mode_t            := CONVERGENT;
    CE_REG        : natural range 0 to 1 := 0;    -- 1: registered, replicated clock enable; every control signal and the input are one clock late (latency + 1) (variant J)
    THREE_MULT    : natural range 0 to 1 := 0;    -- 1: 3-multiplier complex multiply in the stages (variant D)
    TRIVIAL_STAGE : natural range 0 to 1 := 0;    -- 1: stage with D = 2 has no multiplier (variant E)
    TW_W          : natural range 8 to 18 := 18;  -- twiddle width Q2.(TW_W-2), must equal TW_W_GEN of twiddle_pkg (variant C)
    DATA_W        : natural range 12 to 24 := 18  -- datapath/output width Q2.(DATA_W-2); DATA_W + 1 <= 25 (DSP48E1 A port) (variant B)
  );
  port (
    clk       : in  std_logic;
    rst       : in  std_logic;                          -- synchronous, active high
    in_valid  : in  std_logic;
    flush     : in  std_logic;                          -- pulse after the last sample
    in_re     : in  signed(15 downto 0);
    in_im     : in  signed(15 downto 0);
    out_valid : out std_logic;
    out_sof   : out std_logic;                          -- first sample of a frame
    out_k     : out unsigned(LOG2N - 1 downto 0);       -- frequency bin of this sample
    out_re    : out signed(DATA_W - 1 downto 0);
    out_im    : out signed(DATA_W - 1 downto 0)
  );
end entity fft_r2sdf;

architecture rtl of fft_r2sdf is
  constant NN     : positive := 2 ** LOG2N;
  constant LAT    : positive := (NN - 1) + 4 * LOG2N;

  -- offset of the input of stage s (1-based) relative to the global counter
  function stage_offset(m : natural; s : natural) return natural is
    variable o : natural := 0;
  begin
    for t in 1 to s - 1 loop
      o := o + 2 ** (m - t) + 4;
    end loop;
    return o;
  end function stage_offset;

  type sample_arr_t is array (0 to LOG2N) of signed(DATA_W - 1 downto 0);

  -- controller outputs (valid in the input clock) ...
  signal ce_c, zero_in_c, v_in_c, warm_c : std_logic;
  signal n_c, pos_c      : unsigned(LOG2N - 1 downto 0);
  -- ... and what the datapath uses: the same signals, delayed by one clock when CE_REG = 1.
  -- ce_vec(0) serves the valid delay line and 'fresh', ce_vec(s) serves stage s.
  signal ce_vec          : std_logic_vector(LOG2N downto 0);
  signal zero_in, v_in, warm, rst_q : std_logic;
  signal n, pos          : unsigned(LOG2N - 1 downto 0);
  signal in_re_q, in_im_q : signed(15 downto 0);
  signal z_re, z_im      : sample_arr_t;                 -- z(0) = core input, z(s) = stage s output
  signal v_out           : std_logic_vector(0 downto 0);
  signal fresh           : std_logic := '0';             -- last clock edge was enabled
begin

  ctrl : entity work.fft_ctrl
    generic map (LOG2N => LOG2N, LAT => LAT)
    port map (clk => clk, rst => rst, in_valid => in_valid, flush => flush,
              ce => ce_c, zero_in => zero_in_c, v_in => v_in_c, warm => warm_c, n => n_c, pos => pos_c);

  -- CE_REG = 0: the datapath uses the controller outputs directly (original timing).
  direct : if CE_REG = 0 generate
    ce_vec  <= (others => ce_c);
    zero_in <= zero_in_c;
    v_in    <= v_in_c;
    warm    <= warm_c;
    n       <= n_c;
    pos     <= pos_c;
    in_re_q <= in_re;
    in_im_q <= in_im;
    rst_q   <= rst;
  end generate direct;

  -- CE_REG = 1: everything the datapath sees is one clock late, so the clock enable is the output
  -- of a flip-flop (one copy per stage, kept apart with DONT_TOUCH) instead of FSM logic driving
  -- ~1100 loads. The datapath is a pure time-shifted copy of the CE_REG = 0 one: same outputs,
  -- one clock later. No reset needed on these registers (rst_q is the delayed reset).
  registered : if CE_REG = 1 generate
    signal ce_rep : std_logic_vector(LOG2N downto 0) := (others => '0');
    attribute dont_touch : string;
    attribute dont_touch of ce_rep : signal is "true";
  begin
    ce_vec <= ce_rep;
    delay_p : process (clk)
    begin
      if rising_edge(clk) then
        ce_rep  <= (others => ce_c);
        zero_in <= zero_in_c;
        v_in    <= v_in_c;
        warm    <= warm_c;
        n       <= n_c;
        pos     <= pos_c;
        in_re_q <= in_re;
        in_im_q <= in_im;
        rst_q   <= rst;
      end if;
    end process delay_p;
  end generate registered;

  -- Q1.15 -> Q2.16 (one extra fraction bit); zeros while padding / draining
  in_conv : process (all)
  begin
    if DATA_W >= 17 then      -- Q1.15 -> Q2.(DATA_W-2): shift left by DATA_W - 17 (1 for the default 18 bit)
      z_re(0) <= shift_left(resize(in_re_q, DATA_W), maximum(DATA_W - 17, 0));
      z_im(0) <= shift_left(resize(in_im_q, DATA_W), maximum(DATA_W - 17, 0));
    else                      -- narrower datapath: one rounding (variant B), same as model format_input
      z_re(0) <= resize(rnd_shift(in_re_q, maximum(17 - DATA_W, 1), RND_MODE), DATA_W);
      z_im(0) <= resize(rnd_shift(in_im_q, maximum(17 - DATA_W, 1), RND_MODE), DATA_W);
    end if;
    if zero_in = '1' then
      z_re(0) <= (others => '0');
      z_im(0) <= (others => '0');
    end if;
  end process in_conv;

  stages : for s in 1 to LOG2N generate
    constant LOG2D : natural  := LOG2N - s;
    constant OFFS  : natural  := stage_offset(LOG2N, s);
    signal c       : unsigned(LOG2D downto 0);
  begin
    c <= resize(n - to_unsigned(OFFS mod NN, LOG2N), LOG2D + 1);   -- low bits = mod 2*D

    st : entity work.r2sdf_stage
      generic map (LOG2D => LOG2D, DATA_W => DATA_W, TW_W => TW_W, RND_MODE => RND_MODE,
                   THREE_MULT => (THREE_MULT = 1),
                   TRIVIAL_TW => (TRIVIAL_STAGE = 1))
      port map (clk => clk, ce => ce_vec(s), c => c,
                x_re => z_re(s - 1), x_im => z_im(s - 1),
                z_re => z_re(s), z_im => z_im(s));
  end generate stages;

  vdl : entity work.delay_line
    generic map (DEPTH => LAT, WIDTH => 1)
    port map (clk => clk, ce => ce_vec(0), d(0) => v_in, q => v_out);

  -- The output registers hold their value while ce = '0'. out_valid is therefore
  -- qualified with 'fresh' (the last edge was enabled) so that every sample is flagged
  -- valid for exactly one clock, also across gaps in in_valid and the flush clock.
  -- 'warm' masks valid bits that were still inside the (reset-less) valid delay line when
  -- the core was reset in the middle of a frame.
  fresh_p : process (clk)
  begin
    if rising_edge(clk) then
      if rst_q = '1' then
        fresh <= '0';
      else
        fresh <= ce_vec(0);
      end if;
    end if;
  end process fresh_p;

  out_valid <= v_out(0) and fresh and warm;
  out_sof   <= '1' when (v_out(0) and fresh and warm) = '1' and pos = 0 else '0';
  out_k     <= bitrev(pos);
  out_re    <= z_re(LOG2N);
  out_im    <= z_im(LOG2N);

end architecture rtl;
