-- tb_fft.vhd - self-checking test of the complete fft_r2sdf core against fft_bittrue().
-- SIMULATION ONLY. Vectors: model/gen_vectors.py -> sim/vectors/N<n>/<case>_in.txt (Q1.15)
-- and <case>_exp.txt (Q2.16, bit-reversed order, one line "re im" per output sample).
--
-- For every case: stream the input with in_valid = 1, pulse flush one clock after the
-- last sample, then keep clocking until the drain is over. Every out_valid sample must
-- equal the expected value with 0 LSB difference, and out_k / out_sof must follow the
-- output position p = sample index mod N (out_k = bitrev(p), out_sof = (p = 0)).
-- Also checked: exactly as many outputs as inputs (a held output during the un-enabled
-- flush clock must not be flagged valid), and the measured latency L (enabled clocks from
-- the first accepted sample to the first out_valid, the flush clock is not enabled) equals (N - 1) + 4 * LOG2N.
-- Cases run back to back WITHOUT a reset in between, so the return to IDLE is tested too.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use work.fft_pkg.all;
use work.sim_paths_pkg.all;

entity tb_fft is
  generic (LOG2N : natural range 3 to 10 := 3);
end entity tb_fft;

architecture sim of tb_fft is
  constant N          : positive := 2 ** LOG2N;
  constant L_EXPECT   : positive := (N - 1) + 4 * LOG2N;
  constant CLK_PERIOD : time     := 10 ns;
  constant MAXS       : positive := 3 * 1024;
  constant NCASES     : positive := 10;

  type names_t is array (0 to NCASES - 1) of string(1 to 10);
  constant CASES : names_t := ("zeros     ", "dc        ", "impulse   ", "nyquist   ",
                               "tone_on   ", "tone_off  ", "white     ", "corners   ",
                               "fmcw      ", "stream3   ");

  signal clk       : std_logic := '0';
  signal rst       : std_logic := '1';
  signal in_valid  : std_logic := '0';
  signal flush     : std_logic := '0';
  signal in_re     : signed(15 downto 0) := (others => '0');
  signal in_im     : signed(15 downto 0) := (others => '0');
  signal out_valid : std_logic;
  signal out_sof   : std_logic;
  signal out_k     : unsigned(LOG2N - 1 downto 0);
  signal out_re    : signed(17 downto 0);
  signal out_im    : signed(17 downto 0);
  signal all_done  : boolean := false;

  function trim(s : string) return string is
    variable n : natural := s'length;
  begin
    while n > 0 and s(s'left + n - 1) = ' ' loop
      n := n - 1;
    end loop;
    return s(s'left to s'left + n - 1);
  end function trim;

  function sof_of(p : natural) return std_logic is
  begin
    if p = 0 then
      return '1';
    end if;
    return '0';
  end function sof_of;
begin

  clk <= not clk after CLK_PERIOD / 2 when not all_done else '0';

  dut : entity work.fft_r2sdf
    generic map (LOG2N => LOG2N)
    port map (clk => clk, rst => rst, in_valid => in_valid, flush => flush,
              in_re => in_re, in_im => in_im,
              out_valid => out_valid, out_sof => out_sof, out_k => out_k,
              out_re => out_re, out_im => out_im);

  main : process
    type int_arr_t is array (0 to MAXS - 1) of integer;
    file     f      : text;
    variable st     : file_open_status;
    variable l      : line;
    variable a, b   : integer;
    variable in_r, in_i, ex_r, ex_i : int_arr_t := (others => 0);
    variable n_in, n_ex : natural;
    variable errs, nchk, ncase_err : natural := 0;
    variable cyc, oc     : natural;
    variable p           : natural;
    variable first_valid : integer;
    variable l_meas      : integer := -1;
    variable en          : natural;      -- enabled clock edges so far in this case

    procedure load(name : string; is_exp : boolean) is
    begin
      if is_exp then
        file_open(st, f, VEC_DIR & "/N" & integer'image(N) & "/" & name & "_exp.txt", read_mode);
      else
        file_open(st, f, VEC_DIR & "/N" & integer'image(N) & "/" & name & "_in.txt", read_mode);
      end if;
      assert st = open_ok
        report "cannot open vectors for " & name & " - run model/gen_vectors.py"
        severity failure;
      if is_exp then n_ex := 0; else n_in := 0; end if;
      while not endfile(f) loop
        readline(f, l);
        read(l, a);
        read(l, b);
        if is_exp then
          ex_r(n_ex) := a; ex_i(n_ex) := b; n_ex := n_ex + 1;
        else
          in_r(n_in) := a; in_i(n_in) := b; n_in := n_in + 1;
        end if;
      end loop;
      file_close(f);
    end procedure load;

    -- one clock: inputs are already driven, wait for the edge, then check the outputs
    procedure tick is
    begin
      wait until rising_edge(clk);
      wait for 1 ns;
    end procedure tick;

    procedure check_outputs is
    begin
      if out_valid = '1' then
        if first_valid < 0 then
          first_valid := integer(en);
        end if;
        if oc >= n_ex then
          errs := errs + 1;
          ncase_err := ncase_err + 1;
          report "extra output beyond " & integer'image(n_ex) & " samples" severity error;
        else
          p := oc mod N;
          nchk := nchk + 1;
          if to_integer(out_re) /= ex_r(oc) or to_integer(out_im) /= ex_i(oc)
             or out_k /= bitrev(to_unsigned(p, LOG2N))
             or out_sof /= sof_of(p) then
            errs := errs + 1;
            ncase_err := ncase_err + 1;
            if ncase_err <= 5 then
              report "sample " & integer'image(oc) & ": got (" & integer'image(to_integer(out_re))
                   & "," & integer'image(to_integer(out_im)) & ") k=" & integer'image(to_integer(out_k))
                   & " sof=" & std_logic'image(out_sof) & "  expected (" & integer'image(ex_r(oc))
                   & "," & integer'image(ex_i(oc)) & ") k="
                   & integer'image(to_integer(bitrev(to_unsigned(p, LOG2N))))
                severity error;
            end if;
          end if;
        end if;
        oc := oc + 1;
      else
        assert out_sof = '0' report "out_sof set while out_valid = 0" severity error;
      end if;
    end procedure check_outputs;
  begin
    -- reset
    for i in 1 to 3 loop
      tick;
    end loop;
    rst <= '0';
    tick;

    for ci in 0 to NCASES - 1 loop
      load(trim(CASES(ci)), false);
      load(trim(CASES(ci)), true);
      assert n_in = n_ex report "input/expected length mismatch in " & trim(CASES(ci))
        severity failure;
      cyc := 0;
      en := 0;
      oc := 0;
      first_valid := -1;
      ncase_err := 0;

      -- stream the samples back to back
      for t in 0 to n_in - 1 loop
        in_valid <= '1';
        in_re <= to_signed(in_r(t), 16);
        in_im <= to_signed(in_i(t), 16);
        tick;
        en := en + 1;
        check_outputs;
        cyc := cyc + 1;
      end loop;

      -- flush pulse, then drain: L clocks plus margin, then a few idle clocks
      -- in_valid = 0 but the data inputs carry junk: the core must force zeros itself
      in_valid <= '0';
      in_re <= to_signed(12345, 16);
      in_im <= to_signed(-23456, 16);
      flush <= '1';
      tick;
      check_outputs;
      cyc := cyc + 1;
      flush <= '0';
      for t in 1 to L_EXPECT + 8 loop
        tick;
        en := en + 1;
        check_outputs;
        cyc := cyc + 1;
      end loop;

      if oc /= n_ex then
        errs := errs + 1;
        ncase_err := ncase_err + 1;
        report CASES(ci) & ": got " & integer'image(oc) & " outputs, expected "
             & integer'image(n_ex) severity error;
      end if;
      if ci = 0 then
        -- first_valid = enabled edges completed when out_valid first rises (edge 0 = first sample)
        l_meas := first_valid;
        report "measured latency L = " & integer'image(l_meas) & " (expected "
             & integer'image(L_EXPECT) & ")" severity note;
        if l_meas /= L_EXPECT then
          errs := errs + 1;
          report "latency differs from (N-1) + 4*LOG2N" severity error;
        end if;
      end if;
      report trim(CASES(ci)) & ": " & integer'image(ncase_err) & " mismatches" severity note;
    end loop;

    if errs = 0 and nchk > 0 then
      report "PASS: N = " & integer'image(N) & ", " & integer'image(NCASES) & " cases, "
           & integer'image(nchk) & " samples checked, 0 LSB difference, L = "
           & integer'image(l_meas) severity note;
    else
      report "FAIL: " & integer'image(errs) & " mismatches in " & integer'image(nchk)
           & " checked samples" severity failure;
    end if;
    all_done <= true;
    std.env.finish;
    wait;
  end process main;

end architecture sim;
