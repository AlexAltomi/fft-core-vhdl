-- bf2.vhd - radix-2 DIF butterfly with phase multiplexer (combinational).
--
-- Fill phase      (phase_bf = '0'): y  = a          (stored difference goes to the multiplier)
--                                   fb = x          (new sample goes into the delay line)
-- Butterfly phase (phase_bf = '1'): y  = a + x      (sum goes to the multiplier, twiddle 1.0)
--                                   fb = a - x      (difference goes into the delay line)
--
-- Hardware: two DATA_W+1-bit carry-chain adders (re, im) and two subtractors, plus
-- 2:1 multiplexers. In the butterfly phase a holds an input sample (|a| < 2), so
-- a + x and a - x always fit DATA_W+1 bits (Q3.16 for the default 18-bit datapath).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity bf2 is
  generic (
    DATA_W : positive := 18   -- sample width; a, y, fb are DATA_W+1 bits
  );
  port (
    phase_bf : in  std_logic;
    x_re     : in  signed(DATA_W - 1 downto 0);  -- new sample (from previous stage)
    x_im     : in  signed(DATA_W - 1 downto 0);
    a_re     : in  signed(DATA_W downto 0);      -- delay line output
    a_im     : in  signed(DATA_W downto 0);
    y_re     : out signed(DATA_W downto 0);      -- to cmult_round
    y_im     : out signed(DATA_W downto 0);
    fb_re    : out signed(DATA_W downto 0);      -- to delay line input
    fb_im    : out signed(DATA_W downto 0)
  );
end entity bf2;

architecture rtl of bf2 is
  signal xe_re, xe_im : signed(DATA_W downto 0);
begin

  xe_re <= resize(x_re, DATA_W + 1);
  xe_im <= resize(x_im, DATA_W + 1);

  comb : process (all)
  begin
    if phase_bf = '1' then
      y_re  <= a_re + xe_re;
      y_im  <= a_im + xe_im;
      fb_re <= a_re - xe_re;
      fb_im <= a_im - xe_im;
    else
      y_re  <= a_re;
      y_im  <= a_im;
      fb_re <= xe_re;
      fb_im <= xe_im;
    end if;
  end process comb;

end architecture rtl;
