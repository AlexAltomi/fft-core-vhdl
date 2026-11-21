-- fft_ctrl.vhd - control of the R2SDF FFT core: clock enable, sample counter, Moore FSM.
--
-- One global counter n counts enabled clocks (LOG2N bits, wraps every N samples; every
-- stage needs only its low bits). Frame position of the input sample is n, so frames sent
-- back to back stay aligned. The output sample visible after an enabled edge is
-- sample (n - LAT) of the stream, so its frame position is pos = (n - LAT) mod N.
--
-- FSM (Moore):
--   IDLE  : ce = in_valid.  First sample moves to RUN.
--   RUN   : ce = in_valid.  flush = '1' moves to DRAIN.
--   DRAIN : ce = '1', input forced to zero and tagged not valid, for LAT enabled clocks.
--           An R2SDF keeps the last frame inside until new samples push it out; the
--           drain pushes it out. At the end n is cleared and the FSM returns to IDLE,
--           so the next frame starts again at position 0 (no frame is in flight).
-- Synchronous reset clears n, the state and the drain counter. Data registers elsewhere
-- are not reset: garbage is never marked valid.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity fft_ctrl is
  generic (
    LOG2N : natural range 3 to 10 := 8;
    LAT   : positive              -- total latency L = (N - 1) + 4 * LOG2N, enabled clocks
  );
  port (
    clk      : in  std_logic;
    rst      : in  std_logic;
    in_valid : in  std_logic;
    flush    : in  std_logic;
    ce       : out std_logic;                       -- global clock enable
    drain    : out std_logic;                       -- '1' in DRAIN: force input to zero
    v_in     : out std_logic;                       -- input sample is valid data
    n        : out unsigned(LOG2N - 1 downto 0);    -- enabled-clock counter (mod N)
    pos      : out unsigned(LOG2N - 1 downto 0)     -- frame position of the output sample
  );
end entity fft_ctrl;

architecture rtl of fft_ctrl is
  constant NN : positive := 2 ** LOG2N;
  type state_t is (IDLE, RUN, DRAIN_S);
  signal state : state_t := IDLE;
  signal n_r   : unsigned(LOG2N - 1 downto 0) := (others => '0');
  signal dcnt  : natural range 0 to LAT - 1 := 0;
  signal ce_i  : std_logic;
begin

  -- outputs of the state (Moore) combined with the input strobe
  comb : process (all)
  begin
    ce_i  <= in_valid;
    drain <= '0';
    v_in  <= in_valid;
    if state = DRAIN_S then
      ce_i  <= '1';
      drain <= '1';
      v_in  <= '0';
    end if;
  end process comb;

  ce  <= ce_i;
  n   <= n_r;
  pos <= n_r - to_unsigned(LAT mod NN, LOG2N);

  seq : process (clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        state <= IDLE;
        n_r   <= (others => '0');
        dcnt  <= 0;
      else
        if ce_i = '1' then
          n_r <= n_r + 1;
        end if;
        case state is
          when IDLE =>
            if in_valid = '1' then
              if flush = '1' then
                state <= DRAIN_S;
                dcnt  <= 0;
              else
                state <= RUN;
              end if;
            end if;
          when RUN =>
            if flush = '1' then
              state <= DRAIN_S;
              dcnt  <= 0;
            end if;
          when DRAIN_S =>
            if dcnt = LAT - 1 then
              state <= IDLE;
              n_r   <= (others => '0');
            else
              dcnt <= dcnt + 1;
            end if;
        end case;
      end if;
    end if;
  end process seq;

end architecture rtl;
