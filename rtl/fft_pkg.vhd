-- fft_pkg.vhd - shared types and functions for the R2SDF FFT core.
--
-- rnd_shift() is the ONE place where the datapath drops bits. It must match
-- model/fft_model.py round_shift() bit for bit (checked by sim/tb_rnd_shift.vhd).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

package fft_pkg is

  -- Rounding modes, in the same order as the Python model (0, 1, 2).
  type rnd_mode_t is (CONVERGENT, HALF_UP, TRUNCATE);

  -- Divide v by 2**k with rounding. The result has the same width as v;
  -- the caller resizes it (the dropped integer bits are guaranteed zero by design).
  function rnd_shift(v : signed; k : natural; mode : rnd_mode_t) return signed;

  -- Reverse the bit order of v (bin index <-> hardware output position).
  function bitrev(v : unsigned) return unsigned;

  -- True if v can be resized to w bits without changing its value
  -- (all bits from w-1 upward equal the sign bit). Used in simulation assertions.
  function fits(v : signed; w : positive) return boolean;

end package fft_pkg;

package body fft_pkg is

  function rnd_shift(v : signed; k : natural; mode : rnd_mode_t) return signed is
    alias    vv     : signed(v'length - 1 downto 0) is v;
    variable q      : signed(v'length - 1 downto 0);
    variable rest   : std_logic := '0';   -- OR of the bits below the half-LSB
    variable round_up : boolean;
  begin
    if k = 0 then
      return vv;
    end if;
    q := shift_right(vv, k);              -- arithmetic shift = floor(v / 2**k)
    for i in 0 to k - 2 loop
      rest := rest or vv(i);
    end loop;
    case mode is
      when TRUNCATE =>
        round_up := false;
      when HALF_UP =>
        round_up := vv(k - 1) = '1';                              -- remainder >= half
      when CONVERGENT =>
        round_up := vv(k - 1) = '1' and (rest = '1' or q(0) = '1'); -- > half, or tie to even
    end case;
    if round_up then
      return q + 1;
    else
      return q;
    end if;
  end function rnd_shift;

  function bitrev(v : unsigned) return unsigned is
    alias    vv : unsigned(v'length - 1 downto 0) is v;
    variable r  : unsigned(v'length - 1 downto 0);
  begin
    for i in vv'range loop
      r(i) := vv(vv'high - i);
    end loop;
    return r;
  end function bitrev;

  function fits(v : signed; w : positive) return boolean is
    alias vv : signed(v'length - 1 downto 0) is v;
  begin
    if w >= vv'length then
      return true;
    end if;
    for i in w to vv'high loop
      if vv(i) /= vv(w - 1) then
        return false;
      end if;
    end loop;
    return true;
  end function fits;

end package body fft_pkg;
