-- tb_cmult.vhd - self-checking test of cmult_round against the Python model.
-- SIMULATION ONLY. Vectors: model/gen_vectors.py -> sim/vectors/cmult.txt
--
-- Three DUTs (CONVERGENT, HALF_UP, TRUNCATE) see the same stream. ce is dropped on
-- every 7th cycle to prove the pipeline freezes without losing or repeating a value.
-- Expected values travel through a 4-deep queue that shifts only on enabled clocks,
-- so the check is independent of how many stall cycles occur.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use work.fft_pkg.all;
use work.sim_paths_pkg.all;

entity tb_cmult is
  generic (
    VEC_FILE   : string  := VEC_DIR & "/cmult.txt";
    THREE_MULT : natural range 0 to 1 := 0    -- 1: Gauss 3-multiplier form (variant D), must give identical results
  );
end entity tb_cmult;

architecture sim of tb_cmult is
  constant CLK_PERIOD : time     := 10 ns;
  constant CM_LAT     : positive := 4;       -- cmult_round latency in enabled clocks
  constant DIN_W      : positive := 19;
  constant TW_W       : positive := 18;
  constant DOUT_W     : positive := 18;

  signal clk  : std_logic := '0';
  signal ce   : std_logic := '0';
  signal done : boolean   := false;
  signal y_re, y_im : signed(DIN_W - 1 downto 0) := (others => '0');
  signal w_re, w_im : signed(TW_W - 1 downto 0)  := (others => '0');

  type z_array_t is array (0 to 2) of signed(DOUT_W - 1 downto 0);
  signal z_re, z_im : z_array_t;

  type exp_t is record
    valid : boolean;
    lnum  : natural;
    z     : integer_vector(0 to 5);   -- re/im for the three modes
  end record;
  type exp_queue_t is array (0 to CM_LAT - 1) of exp_t;
begin

  clk <= not clk after CLK_PERIOD / 2 when not done else '0';

  -- one DUT per rounding mode, same inputs
  duts : for m in 0 to 2 generate
    dut : entity work.cmult_round
      generic map (DIN_W => DIN_W, TW_W => TW_W, DOUT_W => DOUT_W,
                   RND_MODE => rnd_mode_t'val(m), THREE_MULT => (THREE_MULT = 1))
      port map (clk => clk, ce => ce,
                y_re => y_re, y_im => y_im, w_re => w_re, w_im => w_im,
                z_re => z_re(m), z_im => z_im(m));
  end generate duts;

  stim_check : process
    file     f      : text;
    variable st     : file_open_status;
    variable l      : line;
    variable v      : integer_vector(0 to 9);
    variable q      : exp_queue_t := (others => (valid => false, lnum => 0, z => (others => 0)));
    variable n_in   : natural := 0;
    variable n_chk  : natural := 0;
    variable errs   : natural := 0;
    variable cyc    : natural := 0;
    variable eof    : boolean := false;
    variable ce_v   : std_logic;
    variable got    : integer;
    variable part   : string(1 to 3);
  begin
    file_open(st, f, VEC_FILE, read_mode);
    assert st = open_ok
      report "cannot open " & VEC_FILE & " - run model/gen_vectors.py first" severity failure;

    -- run until the file is consumed and the last result has left the pipeline
    while not (eof and not q(0).valid and not q(1).valid and not q(2).valid and not q(3).valid) loop
      cyc  := cyc + 1;
      if cyc mod 7 = 3 then
        ce_v := '0';
      else
        ce_v := '1';
      end if;

      if ce_v = '1' then
        for i in CM_LAT - 1 downto 1 loop      -- expected values advance with the DUT
          q(i) := q(i - 1);
        end loop;
        q(0).valid := false;
        if not endfile(f) then
          readline(f, l);
          for i in 0 to 9 loop
            read(l, v(i));
          end loop;
          n_in := n_in + 1;
          y_re <= to_signed(v(0), DIN_W);
          y_im <= to_signed(v(1), DIN_W);
          w_re <= to_signed(v(2), TW_W);
          w_im <= to_signed(v(3), TW_W);
          q(0) := (valid => true, lnum => n_in, z => v(4 to 9));
        else
          eof := true;
        end if;
      end if;
      ce <= ce_v;

      wait until rising_edge(clk);
      wait for 1 ns;                            -- let the registered outputs settle

      -- after an enabled clock the DUT output belongs to the entry CM_LAT-1 places back
      if ce_v = '1' and q(CM_LAT - 1).valid then
        n_chk := n_chk + 1;
        for m in 0 to 2 loop
          for c in 0 to 1 loop
            if c = 0 then
              got  := to_integer(z_re(m));
              part := " re";
            else
              got  := to_integer(z_im(m));
              part := " im";
            end if;
            if got /= q(CM_LAT - 1).z(2 * m + c) then
              errs := errs + 1;
              if errs <= 10 then
                report "line " & integer'image(q(CM_LAT - 1).lnum) & " "
                     & rnd_mode_t'image(rnd_mode_t'val(m)) & part
                     & ": got " & integer'image(got)
                     & " expected " & integer'image(q(CM_LAT - 1).z(2 * m + c))
                  severity error;
              end if;
            end if;
          end loop;
        end loop;
      end if;
    end loop;

    file_close(f);
    if errs = 0 and n_chk = n_in and n_in > 0 then
      report "PASS: " & integer'image(n_chk) & " products x 3 rounding modes, "
           & integer'image(cyc) & " cycles incl. ce stalls" severity note;
    else
      report "FAIL: " & integer'image(errs) & " mismatches, " & integer'image(n_chk)
           & " checked of " & integer'image(n_in) severity failure;
    end if;
    done <= true;
    std.env.finish;
    wait;
  end process stim_check;

end architecture sim;
