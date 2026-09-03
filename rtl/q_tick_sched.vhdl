-- q_tick_sched.vhdl -- tick scheduler (VHDL-2008)
--
-- Mirror of quilt-verilog/rtl/q_tick_sched.v.
--
-- A counter that asserts `o_tick` for one cycle every 2^tpw clocks.
-- In QUF, tpw is stored in the ticks section's first u32; the loader
-- captures it into o_tick_tpw.
--
-- What changes from Verilog to VHDL:
--   * The counter is `unsigned(W-1 downto 0)` -- a real counter type.
--   * The compare is a single line: `if counter = 0 then`.
--   * The reload is `counter <= (2**tpw) - 1` (or via shift_left).
--
-- v1 single-clock fabric: this scheduler fires for ALL cells.  v2
-- metronome cells: per-cell phase offsets in the ticks section.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quf_types.all;

entity q_tick_sched is
  generic (
    W : natural := 32  -- counter width
  );
  port (
    clk       : in  std_logic;
    rst_n     : in  std_logic;

    i_tpw     : in  unsigned(4 downto 0);  -- tick period exponent
    i_phase   : in  phase_t;                -- per-cell phase offset
    o_tick    : out std_logic;
    o_period  : out tpw_t
  );
end entity;

architecture rtl of q_tick_sched is
  signal counter  : unsigned(W-1 downto 0) := (others => '0');
  signal period   : tpw_t := (others => '0');
  signal tick_reg : std_logic := '0';
begin

  process (clk)
  begin
    if rising_edge(clk) then
      if rst_n = '0' then
        counter <= (others => '0');
        period <= (others => '0');
        tick_reg <= '0';
      else
        period <= to_unsigned(2**to_integer(i_tpw), 32) when i_tpw < to_unsigned(31, 5)
                  else (others => '0');
        if i_tpw = to_unsigned(0, 5) then
          -- 2^0 = 1: tick every cycle
          tick_reg <= '1';
        elsif counter = to_unsigned(0, W) then
          tick_reg <= '1';
          counter <= shift_left(to_unsigned(1, W), to_integer(i_tpw)) - 1;
        else
          tick_reg <= '0';
          counter <= counter - 1;
        end if;
      end if;
    end if;
  end process;

  process (all)
  begin
    o_tick <= tick_reg;
    o_period <= period;
  end process;

end architecture;
