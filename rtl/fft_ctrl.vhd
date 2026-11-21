-- fft_ctrl.vhd - control of the R2SDF FFT core: clock enable, sample counter, Moore FSM.
--
-- One global counter n counts enabled clocks (LOG2N bits, wraps every N samples; every
-- stage needs only its low bits). Frame position of the input sample is n, so frames sent
-- back to back stay aligned. The output sample visible after an enabled edge is
-- sample (n - LAT) of the stream, so its frame position is pos = (n - LAT) mod N.
--
-- FSM (Moore):
--   IDLE  : ce = in_valid.  First sample moves to RUN.
--   RUN   : ce = in_valid.  flush = '1' moves to DRAIN, or to PAD when the frame is incomplete
--           (the sample accepted in the same clock as flush counts).
--   PAD   : ce = '1', input forced to zero but tagged VALID, until the frame is complete
--           (n wraps to 0). A flush in the middle of a frame therefore yields the FFT of the
--           zero-padded frame with all N outputs valid. in_valid is ignored.
--   DRAIN : ce = '1', input forced to zero and tagged not valid, for LAT enabled clocks.
--           An R2SDF keeps the last frame inside until new samples push it out; the
--           drain pushes it out. At the end n is cleared and the FSM returns to IDLE,
--           so the next frame starts again at position 0 (no frame is in flight).
--           in_valid is ignored while draining (the sender waits LAT clocks after flush).
-- Synchronous reset clears n, the state, the drain counter and the warm-up counter.
-- Data registers elsewhere are not reset: garbage is never marked valid.  The valid delay
-- line (an SRL, no reset) can still hold valid bits of an aborted frame after a reset, so
-- 'warm' stays low until LAT enabled clocks have passed since the reset; the top level
-- masks out_valid with it.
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
    zero_in  : out std_logic;                       -- '1' in PAD and DRAIN: force input to zero
    v_in     : out std_logic;                       -- input sample is valid data
    warm     : out std_logic;                       -- '1' when LAT enabled clocks passed since reset
    n        : out unsigned(LOG2N - 1 downto 0);    -- enabled-clock counter (mod N)
    pos      : out unsigned(LOG2N - 1 downto 0)     -- frame position of the output sample
  );
end entity fft_ctrl;

architecture rtl of fft_ctrl is
  constant NN : positive := 2 ** LOG2N;
  type state_t is (IDLE, RUN, PAD, DRAIN_S);
  signal state : state_t := IDLE;
  signal n_r   : unsigned(LOG2N - 1 downto 0) := (others => '0');
  signal dcnt  : natural range 0 to LAT - 1 := 0;
  signal ce_i  : std_logic;
  signal n_nxt : unsigned(LOG2N - 1 downto 0);       -- value of n after this clock edge
  signal wcnt  : natural range 0 to LAT := 0;        -- enabled clocks since reset, saturating
begin

  -- outputs of the state (Moore) combined with the input strobe
  comb : process (all)
  begin
    ce_i    <= in_valid;
    zero_in <= '0';
    v_in    <= in_valid;
    case state is
      when PAD =>
        ce_i    <= '1';
        zero_in <= '1';
        v_in    <= '1';
      when DRAIN_S =>
        ce_i    <= '1';
        zero_in <= '1';
        v_in    <= '0';
      when others =>
        null;
    end case;
  end process comb;

  n_nxt <= n_r + 1 when ce_i = '1' else n_r;
  warm  <= '1' when wcnt = LAT else '0';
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
        wcnt  <= 0;
      else
        n_r <= n_nxt;
        if ce_i = '1' and wcnt < LAT then
          wcnt <= wcnt + 1;
        end if;
        case state is
          when IDLE =>
            if in_valid = '1' then
              if flush = '1' then
                dcnt <= 0;
                if n_nxt = 0 then
                  state <= DRAIN_S;
                else
                  state <= PAD;
                end if;
              else
                state <= RUN;
              end if;
            end if;
          when RUN =>
            if flush = '1' then
              dcnt <= 0;
              if n_nxt = 0 then
                state <= DRAIN_S;
              else
                state <= PAD;
              end if;
            end if;
          when PAD =>
            if n_nxt = 0 then                   -- frame complete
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
