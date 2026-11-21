-- delay_line.vhd - DEPTH-word shift register with clock enable (the R2SDF feedback memory).
--
-- Hardware: no reset and a plain shift, so Vivado maps it to SRL32 shift registers
-- (32 words per LUT per bit) instead of flip-flops. The initial value of zero is
-- loaded by the FPGA configuration; it only keeps simulation free of 'U' values,
-- the design never relies on it (outputs of the first frame are marked not valid).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity delay_line is
  generic (
    DEPTH : positive := 128;  -- delay in enabled clocks
    WIDTH : positive := 38    -- word width (re & im)
  );
  port (
    clk : in  std_logic;
    ce  : in  std_logic;
    d   : in  std_logic_vector(WIDTH - 1 downto 0);
    q   : out std_logic_vector(WIDTH - 1 downto 0)
  );
end entity delay_line;

architecture rtl of delay_line is
  type word_array_t is array (0 to DEPTH - 1) of std_logic_vector(WIDTH - 1 downto 0);
  signal sr : word_array_t := (others => (others => '0'));
begin

  shift : process (clk)
  begin
    if rising_edge(clk) then
      if ce = '1' then
        sr(0) <= d;
        for i in 1 to DEPTH - 1 loop
          sr(i) <= sr(i - 1);
        end loop;
      end if;
    end if;
  end process shift;

  q <= sr(DEPTH - 1);

end architecture rtl;
