-- tb_stage.vhd - self-checking test of r2sdf_stage against fft_bittrue(trace=...).
-- SIMULATION ONLY. Vectors: model/gen_vectors.py -> sim/vectors/stage/L<k>.txt
--
-- Ten stages (LOG2D = 0..9, D = 1..512) run in parallel, each fed its own stream of
-- 5 frames x 1024 samples taken from the N = 1024 model trace. Every stage has its own
-- ce stall pattern (one dropped enable every 6 + k cycles) to prove that the delay line,
-- the multiplier pipeline and the phase counter all freeze together.
-- Alignment: after enabled edge n the stage output must equal model sample n - (D + 3)
-- (stream delayed by D, plus CM_LAT - 1 = 3 more registers behind the capturing edge).
-- The stream is followed by zeros so that the last frame leaves the stage; the zeros
-- are not checked.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use work.fft_pkg.all;
use work.sim_paths_pkg.all;

entity tb_stage is
  generic (
    VEC_SUBDIR : string  := VEC_DIR & "/stage/L";
    THREE_MULT : boolean := false;    -- true: stages use the 3-multiplier complex multiply (variant D)
    TRIVIAL    : boolean := false     -- true: stage with D = 2 uses swap/negate instead of the multiplier
  );
end entity tb_stage;

architecture sim of tb_stage is
  constant CLK_PERIOD : time     := 10 ns;
  constant CM_LAT     : positive := 4;
  constant DATA_W     : positive := 18;
  constant NSTAGES    : positive := 10;
  constant MAXN       : positive := 8192;

  signal clk      : std_logic := '0';
  signal all_done : boolean   := false;
  signal done_v   : std_logic_vector(0 to NSTAGES - 1) := (others => '0');
  signal errs_v   : integer_vector(0 to NSTAGES - 1)   := (others => 0);
  signal nchk_v   : integer_vector(0 to NSTAGES - 1)   := (others => 0);
begin

  clk <= not clk after CLK_PERIOD / 2 when not all_done else '0';

  stages : for k in 0 to NSTAGES - 1 generate
    constant D : positive := 2 ** k;

    signal ce   : std_logic := '0';
    signal c    : unsigned(k downto 0) := (others => '0');
    signal x_re : signed(DATA_W - 1 downto 0) := (others => '0');
    signal x_im : signed(DATA_W - 1 downto 0) := (others => '0');
    signal z_re : signed(DATA_W - 1 downto 0);
    signal z_im : signed(DATA_W - 1 downto 0);
  begin

    dut : entity work.r2sdf_stage
      generic map (LOG2D => k, DATA_W => DATA_W, TW_W => 18, RND_MODE => CONVERGENT,
                   TRIVIAL_TW => (TRIVIAL and k = 1), THREE_MULT => THREE_MULT)
      port map (clk => clk, ce => ce, c => c, x_re => x_re, x_im => x_im,
                z_re => z_re, z_im => z_im);

    stim_check : process
      type int_arr_t is array (0 to MAXN - 1) of integer;
      file     f      : text;
      variable st     : file_open_status;
      variable l      : line;
      variable v      : integer_vector(0 to 3);
      variable in_re, in_im, ex_re, ex_im : int_arr_t := (others => 0);
      variable n_tot  : natural := 0;
      variable n      : natural := 0;       -- enabled-clock (sample) index
      variable cyc    : natural := 0;
      variable errs   : natural := 0;
      variable nchk   : natural := 0;
      variable e      : integer;
      variable ce_v   : std_logic;
      variable part   : string(1 to 3);
      variable got    : integer;
      variable want   : integer;
    begin
      file_open(st, f, VEC_SUBDIR & integer'image(k) & ".txt", read_mode);
      assert st = open_ok
        report "cannot open " & VEC_SUBDIR & integer'image(k) & ".txt - run model/gen_vectors.py"
        severity failure;
      while not endfile(f) loop
        readline(f, l);
        for i in 0 to 3 loop
          read(l, v(i));
        end loop;
        in_re(n_tot) := v(0);
        in_im(n_tot) := v(1);
        ex_re(n_tot) := v(2);
        ex_im(n_tot) := v(3);
        n_tot := n_tot + 1;
      end loop;
      file_close(f);

      while n < n_tot + D + CM_LAT loop
        cyc := cyc + 1;
        if cyc mod (6 + k) = 3 then
          ce_v := '0';
        else
          ce_v := '1';
        end if;
        ce <= ce_v;
        if ce_v = '1' then
          c <= to_unsigned(n mod (2 * D), k + 1);
          if n < n_tot then
            x_re <= to_signed(in_re(n), DATA_W);
            x_im <= to_signed(in_im(n), DATA_W);
          else
            x_re <= (others => '0');
            x_im <= (others => '0');
          end if;
        end if;

        wait until rising_edge(clk);
        wait for 1 ns;                          -- let the registered outputs settle

        if ce_v = '1' then
          if n >= D + CM_LAT - 1 and n - (D + CM_LAT - 1) < n_tot then
            e := n - (D + CM_LAT - 1);
            nchk := nchk + 1;
            for p in 0 to 1 loop
              if p = 0 then
                got := to_integer(z_re); want := ex_re(e); part := " re";
              else
                got := to_integer(z_im); want := ex_im(e); part := " im";
              end if;
              if got /= want then
                errs := errs + 1;
                if errs <= 5 then
                  report "L" & integer'image(k) & " sample " & integer'image(e) & part
                       & ": got " & integer'image(got) & " expected " & integer'image(want)
                    severity error;
                end if;
              end if;
            end loop;
          end if;
          n := n + 1;
        end if;
      end loop;

      errs_v(k) <= errs;
      nchk_v(k) <= nchk;
      done_v(k) <= '1';
      wait;
    end process stim_check;

  end generate stages;

  finish : process
    variable errs, nchk : natural := 0;
  begin
    wait until done_v = (done_v'range => '1');
    for k in 0 to NSTAGES - 1 loop
      errs := errs + errs_v(k);
      nchk := nchk + nchk_v(k);
    end loop;
    if errs = 0 and nchk > 0 then
      report "PASS: " & integer'image(NSTAGES) & " stages (D = 1..512), "
           & integer'image(nchk) & " samples checked, 0 LSB difference" severity note;
    else
      report "FAIL: " & integer'image(errs) & " mismatches in " & integer'image(nchk)
           & " checked samples" severity failure;
    end if;
    all_done <= true;
    std.env.finish;
    wait;
  end process finish;

end architecture sim;
