-- tb_canary.vhdl -- the canary 0xe435d91d6d92a1d8, computed in simulation.
--
-- FNV-1a 64 over type(1) || id(8 LE) || dials(16 x 2 LE) || neighbors(8*3 LE),
-- for type 1, id 1, dials 1..16, neighbours 2,3,4 (65 bytes), using
-- fnv1a_init and fnv1a_step from quf_types. This is testbench code.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.quf_types.all;

entity tb_canary is
end entity;

architecture sim of tb_canary is
begin
  process is
    variable h : unsigned(63 downto 0);

    -- feed the low n bytes of v, low byte first
    procedure mix (v : natural; n : positive) is
      variable w : unsigned(63 downto 0) := to_unsigned(v, 64);
    begin
      for k in 0 to n - 1 loop
        h := fnv1a_step(h, w(8 * k + 7 downto 8 * k));
      end loop;
    end procedure;
  begin
    h := fnv1a_init;
    mix(1, 1);                                   -- type
    mix(1, 8);                                   -- id
    for i in 1 to 16 loop mix(i, 2); end loop;   -- dials
    for i in 2 to 4 loop mix(i, 8); end loop;    -- neighbours
    assert h = x"E435D91D6D92A1D8"
      report "TB_CANARY FAIL: 0x" & to_hstring(h) severity failure;
    report "TB_CANARY PASS: 0x" & to_hstring(h);
    wait;
  end process;
end architecture;
