-- tb_fft.vhd - self-checking test of the complete fft_r2sdf core against fft_bittrue().
-- SIMULATION ONLY. Vectors: model/gen_vectors.py -> sim/vectors/N<n>/<case>_in.txt (Q1.15)
-- and <case>_exp.txt (Q2.16, bit-reversed order, one line "re im" per output sample).
--
-- Every run streams one case and then flushes. Every out_valid sample must equal the expected
-- value with 0 LSB difference, out_k / out_sof must follow the output position
-- p = sample index mod N (out_k = bitrev(p), out_sof = (p = 0)), and the number of outputs must
-- equal the expected number (a held output or a phantom valid is an error).
--
-- Scenarios (all back to back WITHOUT a reset in between unless the scenario itself resets):
--   1. all cases, in_valid high every clock, flush pulse one clock after the last sample
--      (the first case also measures L: enabled clocks from the first sample to the first
--       out_valid must equal (N - 1) + 4 * LOG2N; the flush clock is not enabled)
--   2. all cases with pseudo-random gaps in in_valid (1..8 idle clocks, a long gap every 97th
--      sample), junk on the data inputs while in_valid = 0
--   3. flush together with the last sample; the same with gaps and a partial frame
--   4. in_valid = 1 with junk data during the drain: must be ignored (documented behaviour)
--   5. reset in the middle of a frame (after 1 sample, after N/2 + 1 samples) and in the middle
--      of the drain, each followed by a clean run that must give the exact output, the exact
--      count (no phantom valid from the aborted frame) and the exact latency L
--   The case "partial" stops after 5N/8 samples of its second frame: flush must zero-pad it to
--   the frame end, so all N outputs of that frame are valid and equal the FFT of the padded input.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use work.fft_pkg.all;
use work.sim_paths_pkg.all;

entity tb_fft is
  generic (
    LOG2N         : natural range 3 to 10 := 3;
    CE_REG        : natural range 0 to 1  := 0;    -- 1: registered, replicated clock enable, latency + 1 (variant J)
    THREE_MULT    : natural range 0 to 1  := 0;    -- 1: 3-multiplier complex multiply in every stage (variant D)
    TRIVIAL_STAGE : natural range 0 to 1  := 0;    -- 1: stage with D = 2 without multiplier (variant E)
    TW_W          : natural range 8 to 18 := 18;   -- twiddle width (variant C); needs a twiddle_pkg of the same width
    DATA_W        : natural range 12 to 24 := 18   -- datapath / output width Q2.(DATA_W-2) (variant B)
  );
end entity tb_fft;

architecture sim of tb_fft is
  constant N          : positive := 2 ** LOG2N;
  constant L_EXPECT   : positive := (N - 1) + 4 * LOG2N + CE_REG;   -- CE_REG adds one input/control register stage
  constant CLK_PERIOD : time     := 10 ns;
  constant MAXS       : positive := 3 * 1024;
  constant NCASES     : positive := 11;

  type names_t is array (0 to NCASES - 1) of string(1 to 10);
  constant CASES : names_t := ("zeros     ", "dc        ", "impulse   ", "nyquist   ",
                               "tone_on   ", "tone_off  ", "white     ", "corners   ",
                               "fmcw      ", "stream3   ", "partial   ");

  type mode_t is (M_PLAIN, M_FLUSH_WITH_LAST, M_DRAIN_JUNK);

  signal clk       : std_logic := '0';
  signal rst       : std_logic := '1';
  signal in_valid  : std_logic := '0';
  signal flush     : std_logic := '0';
  signal in_re     : signed(15 downto 0) := (others => '0');
  signal in_im     : signed(15 downto 0) := (others => '0');
  signal out_valid : std_logic;
  signal out_sof   : std_logic;
  signal out_k     : unsigned(LOG2N - 1 downto 0);
  signal out_re    : signed(DATA_W - 1 downto 0);
  signal out_im    : signed(DATA_W - 1 downto 0);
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
    generic map (LOG2N => LOG2N, TRIVIAL_STAGE => TRIVIAL_STAGE, THREE_MULT => THREE_MULT, CE_REG => CE_REG, TW_W => TW_W, DATA_W => DATA_W)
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
    variable n_in, n_ex  : natural := 0;
    variable errs, nchk, runs : natural := 0;
    variable run_err     : natural;
    variable oc, p       : natural;
    variable first_valid : integer;
    variable en          : natural;      -- enabled clock edges so far in this run
    variable l_meas      : integer := -1;
    variable lfsr        : unsigned(15 downto 0) := x"ACE1";
    variable gaps        : natural;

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

    -- one clock: inputs are already driven, wait for the edge, then let outputs settle
    procedure tick is
    begin
      wait until rising_edge(clk);
      wait for 1 ns;
    end procedure tick;

    procedure step_lfsr is
    begin
      lfsr := (lfsr(0) xor lfsr(2) xor lfsr(3) xor lfsr(5)) & lfsr(15 downto 1);
    end procedure step_lfsr;

    -- junk on the data inputs (used whenever in_valid = 0 or must be ignored)
    procedure drive_junk is
    begin
      step_lfsr;
      in_re <= to_signed(to_integer(lfsr(15 downto 1)) - 16384, 16);
      in_im <= to_signed(16383 - to_integer(lfsr(14 downto 0)), 16);
    end procedure drive_junk;

    procedure check_outputs is
    begin
      if out_valid = '1' then
        if first_valid < 0 then
          first_valid := integer(en);
        end if;
        if oc >= n_ex then
          errs := errs + 1;
          run_err := run_err + 1;
          if run_err <= 5 then
            report "extra output beyond " & integer'image(n_ex) & " samples" severity error;
          end if;
        else
          p := oc mod N;
          nchk := nchk + 1;
          if to_integer(out_re) /= ex_r(oc) or to_integer(out_im) /= ex_i(oc)
             or out_k /= bitrev(to_unsigned(p, LOG2N))
             or out_sof /= sof_of(p) then
            errs := errs + 1;
            run_err := run_err + 1;
            if run_err <= 5 then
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
        if out_sof /= '0' then
          errs := errs + 1;
          run_err := run_err + 1;
          report "out_sof set while out_valid = 0" severity error;
        end if;
      end if;
    end procedure check_outputs;

    procedure do_reset is
    begin
      in_valid <= '0';
      flush    <= '0';
      rst      <= '1';
      tick;
      tick;
      rst      <= '0';
      tick;
    end procedure do_reset;

    -- stream one case and flush.
    --   stop_samples > 0 : stop streaming after that many samples and return (no flush, no checks)
    --   stop_drain   > 0 : return after that many drain clocks (no final checks)
    procedure run_case(name : string; mode : mode_t; gapped : boolean; measure : boolean;
                       stop_samples : natural; stop_drain : natural) is
      variable stopped : boolean := false;
    begin
      load(name, false);
      load(name, true);
      oc := 0;
      en := 0;
      first_valid := -1;
      run_err := 0;

      for t in 0 to n_in - 1 loop
        exit when stopped;
        if gapped then
          step_lfsr;
          gaps := 0;
          if lfsr(1 downto 0) = "00" then
            gaps := 1 + to_integer(lfsr(4 downto 2));
          end if;
          if t mod 97 = 96 then
            gaps := 25;
          end if;
          for g in 1 to gaps loop
            in_valid <= '0';
            drive_junk;
            tick;
            check_outputs;
          end loop;
        end if;
        in_valid <= '1';
        in_re <= to_signed(in_r(t), 16);
        in_im <= to_signed(in_i(t), 16);
        if mode = M_FLUSH_WITH_LAST and t = n_in - 1 then
          flush <= '1';
        end if;
        tick;
        en := en + 1;
        check_outputs;
        flush <= '0';
        if stop_samples > 0 and t + 1 = stop_samples then
          stopped := true;
        end if;
      end loop;
      if stopped then
        in_valid <= '0';
        return;
      end if;

      in_valid <= '0';
      drive_junk;
      if mode /= M_FLUSH_WITH_LAST then
        if gapped then
          for g in 1 to 3 loop
            tick;
            check_outputs;
          end loop;
        end if;
        flush <= '1';                       -- flush clock: ce = 0, not an enabled clock
        tick;
        check_outputs;
        flush <= '0';
      end if;

      -- zero padding (partial frame, up to N clocks) + drain (L clocks) + margin
      for t in 1 to L_EXPECT + N + 8 loop
        if mode = M_DRAIN_JUNK and t >= 3 and t <= 7 then
          in_valid <= '1';                  -- must be ignored while the core drains
          drive_junk;
        else
          in_valid <= '0';
          drive_junk;
        end if;
        tick;
        en := en + 1;
        check_outputs;
        if stop_drain > 0 and t = stop_drain then
          in_valid <= '0';
          return;
        end if;
      end loop;
      in_valid <= '0';

      if oc /= n_ex then
        errs := errs + 1;
        run_err := run_err + 1;
        report name & ": got " & integer'image(oc) & " outputs, expected "
             & integer'image(n_ex) severity error;
      end if;
      if measure then
        l_meas := first_valid;
        if first_valid /= L_EXPECT then
          errs := errs + 1;
          run_err := run_err + 1;
          report name & ": measured latency L = " & integer'image(first_valid)
               & ", expected " & integer'image(L_EXPECT) severity error;
        end if;
      end if;
      runs := runs + 1;
      if run_err > 0 then
        report name & ": " & integer'image(run_err) & " errors in this run" severity error;
      end if;
    end procedure run_case;
  begin
    -- reset
    for i in 1 to 3 loop
      tick;
    end loop;
    rst <= '0';
    tick;

    -- 1. plain streaming, latency measured on the first case
    for ci in 0 to NCASES - 1 loop
      run_case(trim(CASES(ci)), M_PLAIN, false, ci = 0, 0, 0);
    end loop;

    -- 2. random gaps in in_valid
    for ci in 0 to NCASES - 1 loop
      run_case(trim(CASES(ci)), M_PLAIN, true, false, 0, 0);
    end loop;

    -- 3. flush together with the last sample
    run_case("white",   M_FLUSH_WITH_LAST, false, false, 0, 0);
    run_case("partial", M_FLUSH_WITH_LAST, true,  false, 0, 0);

    -- 4. in_valid with junk during the drain is ignored
    run_case("tone_off", M_DRAIN_JUNK, false, false, 0, 0);
    run_case("fmcw",     M_DRAIN_JUNK, true,  false, 0, 0);

    -- 5. reset in the middle of a frame / of the drain, then a clean run with exact L
    run_case("tone_off", M_PLAIN, false, false, 1, 0);
    do_reset;
    run_case("white", M_PLAIN, false, true, 0, 0);

    run_case("tone_off", M_PLAIN, false, false, N / 2 + 1, 0);
    do_reset;
    run_case("white", M_PLAIN, false, true, 0, 0);

    run_case("tone_off", M_PLAIN, false, false, 0, L_EXPECT / 2);
    do_reset;
    run_case("white", M_PLAIN, false, true, 0, 0);

    if errs = 0 and nchk > 0 then
      report "PASS: N = " & integer'image(N) & ", " & integer'image(runs) & " runs, "
           & integer'image(nchk) & " samples checked, 0 LSB difference, L = "
           & integer'image(l_meas) severity note;
    else
      report "FAIL: " & integer'image(errs) & " errors in " & integer'image(nchk)
           & " checked samples" severity failure;
    end if;
    all_done <= true;
    std.env.finish;
    wait;
  end process main;

end architecture sim;
