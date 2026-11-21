-- tb_delay_line.vhd - self-checking test of delay_line for DEPTH = 1, 2, 5 and 128.
-- SIMULATION ONLY. Pseudo-random data (fixed seed) and pseudo-random ce stalls;
-- a reference queue that shifts only on enabled clocks gives the expected output.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

entity tb_delay_line is
end entity tb_delay_line;

architecture sim of tb_delay_line is
  constant CLK_PERIOD : time     := 10 ns;
  constant WIDTH      : positive := 38;
  constant N_CYCLES   : positive := 2000;
  type depth_list_t is array (natural range <>) of positive;
  constant DEPTHS     : depth_list_t := (1, 2, 5, 128);
  constant MAXD       : positive := 128;

  type word_array_t is array (natural range <>) of std_logic_vector(WIDTH - 1 downto 0);
  signal clk  : std_logic := '0';
  signal ce   : std_logic := '0';
  signal done : boolean   := false;
  signal d    : std_logic_vector(WIDTH - 1 downto 0) := (others => '0');
  signal q    : word_array_t(DEPTHS'range);
begin

  clk <= not clk after CLK_PERIOD / 2 when not done else '0';

  duts : for i in DEPTHS'range generate
    dut : entity work.delay_line
      generic map (DEPTH => DEPTHS(i), WIDTH => WIDTH)
      port map (clk => clk, ce => ce, d => d, q => q(i));
  end generate duts;

  stim_check : process
    variable seed1, seed2 : positive := 12345;
    variable r            : real;
    variable hist         : word_array_t(0 to MAXD) := (others => (others => '0'));
    variable n_en, errs   : natural := 0;
    variable dv           : std_logic_vector(WIDTH - 1 downto 0);
  begin
    for cyc in 1 to N_CYCLES loop
      uniform(seed1, seed2, r);
      if r > 0.2 then                            -- about 20 % stall cycles
        ce <= '1';
      else
        ce <= '0';
      end if;
      for b in 0 to WIDTH - 1 loop
        uniform(seed1, seed2, r);
        if r > 0.5 then
          dv(b) := '1';
        else
          dv(b) := '0';
        end if;
      end loop;
      d <= dv;
      wait until rising_edge(clk);
      wait for 1 ns;
      if ce = '1' then
        hist(1 to MAXD) := hist(0 to MAXD - 1);  -- hist(k) = word written k enabled clocks ago
        hist(0) := dv;
        n_en := n_en + 1;
        for i in DEPTHS'range loop
          -- only check once the line has been filled with known words
          if n_en >= DEPTHS(i) and q(i) /= hist(DEPTHS(i) - 1) then
            errs := errs + 1;
            if errs <= 10 then
              report "DEPTH " & integer'image(DEPTHS(i)) & " mismatch at cycle "
                   & integer'image(cyc) severity error;
            end if;
          end if;
        end loop;
      end if;
    end loop;
    if errs = 0 then
      report "PASS: depths 1, 2, 5, 128 over " & integer'image(N_CYCLES) & " cycles ("
           & integer'image(n_en) & " enabled)" severity note;
    else
      report "FAIL: " & integer'image(errs) & " mismatches" severity failure;
    end if;
    done <= true;
    std.env.finish;
    wait;
  end process stim_check;

end architecture sim;
