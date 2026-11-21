-- cmult_round.vhd - pipelined complex multiplier with /2 scaling and one rounding.
--
--   z = rnd_shift( y * w , SHIFT )      SHIFT = (TW_W - 2) + 1  (twiddle Q-bits + the /2)
--   z_re = rnd(y_re*w_re - y_im*w_im),  z_im = rnd(y_re*w_im + y_im*w_re)
--
-- Hardware: four real products of DIN_W x TW_W bits (19 x 18 by default). Each maps to
-- one DSP48E1 (25 x 18 multiplier): register 1 = A/B input registers, register 2 = M
-- (multiplier) register, register 3 = P register after the post-adder, register 4 =
-- rounding in fabric. Latency = CM_LAT = 4 enabled clocks; ce freezes every register.
-- No reset: the DSP registers do not need one, and garbage in the first frame is
-- flagged not valid by the top level. Initial values only keep simulation clean.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.fft_pkg.all;

entity cmult_round is
  generic (
    DIN_W    : positive   := 19;          -- y width, Q3.(DIN_W-3)
    TW_W     : positive   := 18;          -- w width, Q2.(TW_W-2)
    DOUT_W   : positive   := 18;          -- z width, Q2.(DOUT_W-2)
    RND_MODE : rnd_mode_t := CONVERGENT
  );
  port (
    clk  : in  std_logic;
    ce   : in  std_logic;
    y_re : in  signed(DIN_W - 1 downto 0);
    y_im : in  signed(DIN_W - 1 downto 0);
    w_re : in  signed(TW_W - 1 downto 0);
    w_im : in  signed(TW_W - 1 downto 0);
    z_re : out signed(DOUT_W - 1 downto 0);
    z_im : out signed(DOUT_W - 1 downto 0)
  );
end entity cmult_round;

architecture rtl of cmult_round is
  constant SHIFT  : natural  := TW_W - 1;        -- (TW_W - 2) fraction bits + 1 for /2
  constant PROD_W : positive := DIN_W + TW_W;    -- one real product
  constant SUM_W  : positive := PROD_W + 1;      -- sum or difference of two products

  -- register 1: inputs (DSP A/B registers)
  signal yr1, yi1 : signed(DIN_W - 1 downto 0) := (others => '0');
  signal wr1, wi1 : signed(TW_W - 1 downto 0)  := (others => '0');
  -- register 2: products (DSP M registers)
  signal p_rr, p_ii, p_ri, p_ir : signed(PROD_W - 1 downto 0) := (others => '0');
  -- register 3: complex product (DSP P registers)
  signal s_re, s_im : signed(SUM_W - 1 downto 0) := (others => '0');
  -- register 4: rounded and scaled output
  signal z_re_r, z_im_r : signed(DOUT_W - 1 downto 0) := (others => '0');
begin

  pipe : process (clk)
    variable r_re, r_im : signed(SUM_W - 1 downto 0);
  begin
    if rising_edge(clk) then
      if ce = '1' then
        -- 1: input registers
        yr1 <= y_re;
        yi1 <= y_im;
        wr1 <= w_re;
        wi1 <= w_im;
        -- 2: four real products
        p_rr <= yr1 * wr1;
        p_ii <= yi1 * wi1;
        p_ri <= yr1 * wi1;
        p_ir <= yi1 * wr1;
        -- 3: post-adder
        s_re <= resize(p_rr, SUM_W) - resize(p_ii, SUM_W);
        s_im <= resize(p_ri, SUM_W) + resize(p_ir, SUM_W);
        -- 4: one rounding, drop SHIFT bits, keep DOUT_W bits
        r_re := rnd_shift(s_re, SHIFT, RND_MODE);
        r_im := rnd_shift(s_im, SHIFT, RND_MODE);
        -- simulation-only check: the dropped integer bits must be pure sign extension
        assert fits(r_re, DOUT_W) and fits(r_im, DOUT_W)
          report "cmult_round: result exceeds " & integer'image(DOUT_W) & " bits (overflow)"
          severity failure;
        z_re_r <= resize(r_re, DOUT_W);
        z_im_r <= resize(r_im, DOUT_W);
      end if;
    end if;
  end process pipe;

  z_re <= z_re_r;
  z_im <= z_im_r;

end architecture rtl;
