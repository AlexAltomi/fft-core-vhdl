-- fft_r2sdf_rnd.vhd - SYNTHESIS-STUDY WRAPPER (not part of the core, lives in syn/, not rtl/).
-- Vivado cannot set an enumeration generic from the command line (it passes the value as a string),
-- so this wrapper selects the rounding mode by integer: 0 = CONVERGENT, 1 = HALF_UP, 2 = TRUNCATE
-- (the order of rnd_mode_t in fft_pkg). It only forwards ports; the core is unchanged.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.fft_pkg.all;

entity fft_r2sdf_rnd is
  generic (
    LOG2N   : natural range 3 to 10 := 8;
    RND_SEL : natural range 0 to 2  := 0
  );
  port (
    clk       : in  std_logic;
    rst       : in  std_logic;
    in_valid  : in  std_logic;
    flush     : in  std_logic;
    in_re     : in  signed(15 downto 0);
    in_im     : in  signed(15 downto 0);
    out_valid : out std_logic;
    out_sof   : out std_logic;
    out_k     : out unsigned(LOG2N - 1 downto 0);
    out_re    : out signed(17 downto 0);
    out_im    : out signed(17 downto 0)
  );
end entity fft_r2sdf_rnd;

architecture rtl of fft_r2sdf_rnd is
begin
  core : entity work.fft_r2sdf
    generic map (LOG2N => LOG2N, RND_MODE => rnd_mode_t'val(RND_SEL))
    port map (clk => clk, rst => rst, in_valid => in_valid, flush => flush,
              in_re => in_re, in_im => in_im, out_valid => out_valid, out_sof => out_sof,
              out_k => out_k, out_re => out_re, out_im => out_im);
end architecture rtl;
