-- r2sdf_stage.vhd - one radix-2 DIF single-path delay feedback stage, latency D + 4.
--
-- Structure (per stage):   x -> bf2 -> cmult_round -> z
--                                ^  |
--                                |  v   delay_line (D words, re & im, DATA_W+1 bits each)
--                                +--+
-- The stage is driven by the global control through c = (n - O_s) mod 2*D, aligned with x:
--   c <  D (fill phase)      : delay line output (stored difference) * W[c] / 2 -> z,
--                              the new sample is stored.
--   c >= D (butterfly phase) : (a + x) * 1.0 / 2 -> z, the difference a - x is stored.
-- Twiddle W[c] = master table index c * 2**(9 - LOG2D)  (the same index the Python model
-- uses: i * 2**(s-1) * (1024/N) with D = N / 2**s).  The stage therefore depends on
-- LOG2D only, not on N.
--
-- Timing: with enabled-clock index n for the input x, z after enabled edge n carries
-- the model output sample (n - D - 3) of this stage, i.e. the stream is delayed by
-- D + CM_LAT = D + 4 enabled clocks relative to the stage input.  The control uses the
-- same constant for every stage, so the last stage (D = 1, twiddle always 1.0) has no
-- multiplier but the same four register levels.
--
-- TRIVIAL_TW (variant E, only for LOG2D = 1, D = 2): the twiddles of that stage are exactly
-- W[0] = 1 and W[1] = -j for every N, so the multiplier is replaced by a swap and negate
-- ((a + jb) * (-j) = b - ja) in front of the same three registers and the same single rounding.
-- rnd_shift(v * 2**(TW_W-2), TW_W-1) = rnd_shift(v, 1) for all three rounding modes, so the
-- output is bit-identical (checked exhaustively in Python and by tb_stage / tb_fft).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.fft_pkg.all;
use work.twiddle_pkg.all;

entity r2sdf_stage is
  generic (
    LOG2D    : natural    := 7;            -- D = 2**LOG2D = N / 2**s, 0 .. 9
    DATA_W   : positive   := 18;           -- sample width Q2.(DATA_W-2)
    TW_W     : positive   := 18;           -- twiddle width Q2.(TW_W-2)
    RND_MODE : rnd_mode_t := CONVERGENT;
    THREE_MULT : boolean   := false;   -- variant D: 3-multiplier complex multiply
    TRIVIAL_TW : boolean  := false         -- LOG2D = 1 only: swap/negate instead of the multiplier
  );
  port (
    clk  : in  std_logic;
    ce   : in  std_logic;
    c    : in  unsigned(LOG2D downto 0);   -- stage phase counter, aligned with x
    x_re : in  signed(DATA_W - 1 downto 0);
    x_im : in  signed(DATA_W - 1 downto 0);
    z_re : out signed(DATA_W - 1 downto 0);
    z_im : out signed(DATA_W - 1 downto 0)
  );
end entity r2sdf_stage;

architecture rtl of r2sdf_stage is
  constant D      : positive := 2 ** LOG2D;
  constant WORD_W : positive := DATA_W + 1;            -- delay-line word per component

  signal phase_bf : std_logic;
  signal a_re, a_im   : signed(DATA_W downto 0);       -- delay line output
  signal y_re, y_im   : signed(DATA_W downto 0);       -- bf2 -> multiplier / last-stage path
  signal fb_re, fb_im : signed(DATA_W downto 0);       -- bf2 -> delay line input
  signal dl_d, dl_q   : std_logic_vector(2 * WORD_W - 1 downto 0);
begin

  assert LOG2D <= 9
    report "r2sdf_stage: LOG2D must be 0..9 (master twiddle table has 512 entries)"
    severity failure;
  assert TW_W = TW_W_GEN
    report "r2sdf_stage: TW_W differs from the generated twiddle table; rerun gen_twiddles.py --tw-w"
    severity failure;

  phase_bf <= c(LOG2D);                                -- MSB of c: 0 = fill, 1 = butterfly

  -- feedback memory: {re, im} packed into one word, no reset (SRL32)
  dl_d <= std_logic_vector(fb_re) & std_logic_vector(fb_im);
  dl : entity work.delay_line
    generic map (DEPTH => D, WIDTH => 2 * WORD_W)
    port map (clk => clk, ce => ce, d => dl_d, q => dl_q);
  a_re <= signed(dl_q(2 * WORD_W - 1 downto WORD_W));
  a_im <= signed(dl_q(WORD_W - 1 downto 0));

  bf : entity work.bf2
    generic map (DATA_W => DATA_W)
    port map (phase_bf => phase_bf, x_re => x_re, x_im => x_im,
              a_re => a_re, a_im => a_im,
              y_re => y_re, y_im => y_im, fb_re => fb_re, fb_im => fb_im);

  ------------------------------------------------------------------ stages with a multiplier
  with_mult : if LOG2D > 0 and not (TRIVIAL_TW and LOG2D = 1) generate
    constant STEP : positive := 2 ** (9 - LOG2D);      -- master-table stride
    constant ONE  : integer  := 2 ** (TW_W - 2);       -- 1.0 in Q2.(TW_W-2)
    type rom_t is array (0 to D - 1) of signed(TW_W - 1 downto 0);
    function make_rom(imag : boolean) return rom_t is
      variable r : rom_t;
    begin
      for i in 0 to D - 1 loop
        if imag then
          r(i) := to_signed(TW_IM(i * STEP), TW_W);
        else
          r(i) := to_signed(TW_RE(i * STEP), TW_W);
        end if;
      end loop;
      return r;
    end function make_rom;
    constant ROM_RE : rom_t := make_rom(false);
    constant ROM_IM : rom_t := make_rom(true);
    signal idx          : natural range 0 to D - 1;
    signal w_re, w_im   : signed(TW_W - 1 downto 0);
  begin
    idx <= to_integer(c(LOG2D - 1 downto 0));

    -- fill phase: W[c]; butterfly phase: exactly 1.0 (the /2 happens in the multiplier)
    tw : process (all)
    begin
      if phase_bf = '1' then
        w_re <= to_signed(ONE, TW_W);
        w_im <= (others => '0');
      else
        w_re <= ROM_RE(idx);
        w_im <= ROM_IM(idx);
      end if;
    end process tw;

    cm : entity work.cmult_round
      generic map (DIN_W => DATA_W + 1, TW_W => TW_W, DOUT_W => DATA_W, RND_MODE => RND_MODE,
                   THREE_MULT => THREE_MULT)
      port map (clk => clk, ce => ce, y_re => y_re, y_im => y_im,
                w_re => w_re, w_im => w_im, z_re => z_re, z_im => z_im);
  end generate with_mult;

  ------------------------------------------------------------------ trivial twiddles (D = 2)
  -- fill phase, c(0) = 0: W = 1  -> z = y / 2
  -- fill phase, c(0) = 1: W = -j -> z = (y_im - j*y_re) / 2
  -- butterfly phase: W = 1.  Same four register levels as cmult_round, no DSP48E1.
  trivial_stage : if TRIVIAL_TW and LOG2D = 1 generate
    signal swap         : std_logic;
    signal r1_re, r1_im : signed(DATA_W + 1 downto 0) := (others => '0');   -- one extra bit for -y
    signal r2_re, r2_im : signed(DATA_W + 1 downto 0) := (others => '0');
    signal r3_re, r3_im : signed(DATA_W + 1 downto 0) := (others => '0');
    signal r4_re, r4_im : signed(DATA_W - 1 downto 0) := (others => '0');
  begin
    swap <= (not phase_bf) and c(0);
    pipe : process (clk)
      variable q_re, q_im : signed(DATA_W + 1 downto 0);
    begin
      if rising_edge(clk) then
        if ce = '1' then
          if swap = '1' then
            r1_re <= resize(y_im, DATA_W + 2);
            r1_im <= -resize(y_re, DATA_W + 2);
          else
            r1_re <= resize(y_re, DATA_W + 2);
            r1_im <= resize(y_im, DATA_W + 2);
          end if;
          r2_re <= r1_re;
          r2_im <= r1_im;
          r3_re <= r2_re;
          r3_im <= r2_im;
          q_re := rnd_shift(r3_re, 1, RND_MODE);
          q_im := rnd_shift(r3_im, 1, RND_MODE);
          assert fits(q_re, DATA_W) and fits(q_im, DATA_W)
            report "r2sdf_stage: trivial stage result exceeds " & integer'image(DATA_W) & " bits"
            severity failure;
          r4_re <= resize(q_re, DATA_W);
          r4_im <= resize(q_im, DATA_W);
        end if;
      end if;
    end process pipe;
    z_re <= r4_re;
    z_im <= r4_im;
  end generate trivial_stage;

  ------------------------------------------------------------------ last stage (D = 1)
  -- Twiddle is always 1.0, so z = rnd_shift(y, 1).  Same four register levels as
  -- cmult_round so that every stage has the same latency (CM_LAT = 4).
  last_stage : if LOG2D = 0 generate
    signal r1_re, r1_im : signed(DATA_W downto 0) := (others => '0');
    signal r2_re, r2_im : signed(DATA_W downto 0) := (others => '0');
    signal r3_re, r3_im : signed(DATA_W downto 0) := (others => '0');
    signal r4_re, r4_im : signed(DATA_W - 1 downto 0) := (others => '0');
  begin
    pipe : process (clk)
      variable q_re, q_im : signed(DATA_W downto 0);
    begin
      if rising_edge(clk) then
        if ce = '1' then
          r1_re <= y_re;
          r1_im <= y_im;
          r2_re <= r1_re;
          r2_im <= r1_im;
          r3_re <= r2_re;
          r3_im <= r2_im;
          q_re := rnd_shift(r3_re, 1, RND_MODE);
          q_im := rnd_shift(r3_im, 1, RND_MODE);
          -- simulation-only check: the dropped integer bit must be pure sign extension
          assert fits(q_re, DATA_W) and fits(q_im, DATA_W)
            report "r2sdf_stage: last stage result exceeds " & integer'image(DATA_W) & " bits"
            severity failure;
          r4_re <= resize(q_re, DATA_W);
          r4_im <= resize(q_im, DATA_W);
        end if;
      end if;
    end process pipe;
    z_re <= r4_re;
    z_im <= r4_im;
  end generate last_stage;

end architecture rtl;
