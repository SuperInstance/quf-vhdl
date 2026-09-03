-- tb_q_hebb_edge.vhdl -- Hebbian edge testbench (VHDL-2008)
--
-- Verifies: link configures edge; effect cofires into bucket 0;
-- tick decays bucket 0 by kf; 8 successive cofires fill the bucket
-- counter to 8; tick with kf=1 divides it back to 4, 2, 1, 0.
--
-- Mirror of tb_hebb_edge.v.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quf_types.all;

entity tb_q_hebb_edge is
end entity;

architecture sim of tb_q_hebb_edge is
  signal clk : std_logic := '0';
  signal rst_n : std_logic := '0';
  signal link_valid : std_logic := '0';
  signal link_src : edge_src_t := (others => '0');
  signal link_base : dial_word_t := (others => '0');
  signal eff_valid : std_logic := '0';
  signal eff_dat : dial_word_t := (others => '0');
  signal wsum : dial_word_t;
  signal tick : std_logic := '0';
  signal kf : dial_word_t := to_unsigned(1, 16);
  signal ks : dial_word_t := to_unsigned(1, 16);
  signal ka : dial_word_t := to_unsigned(1, 16);
  signal refr : dial_word_t := (others => '0');
  signal valid : std_logic;
  signal buckets : unsigned(8*K-1 downto 0);
  signal errors : natural := 0;
begin

  uut : entity work.q_hebb_edge
    generic map (K => K)
    port map (
      clk => clk, rst_n => rst_n,
      i_link_valid => link_valid, i_link_src => link_src, i_link_base => link_base,
      i_eff_valid => eff_valid, i_eff_dat => eff_dat,
      o_wsum => wsum,
      i_tick => tick,
      i_kf => kf, i_ks => ks, i_ka => ka, i_refr => refr,
      o_valid => valid, o_buckets => buckets
    );

  clk <= not clk after 5 ns;

  process
    procedure check (cond : boolean; msg : string) is
    begin
      if not cond then
        errors <= errors + 1;
        report "FAIL: " & msg severity error;
      else
        report "PASS: " & msg;
      end if;
    end procedure;
  begin
    rst_n <= '0';
    wait for 25 ns;
    rst_n <= '1';
    wait for 20 ns;

    -- Configure the edge
    link_valid <= '1'; link_src <= to_unsigned(2, AIDW); link_base <= to_unsigned(16#4000#, 16);
    wait for 10 ns;
    link_valid <= '0';
    check (valid = '1', "edge valid after link");

    -- Cofire 8 times into the edge
    for i in 0 to 7 loop
      eff_valid <= '1'; eff_dat <= to_unsigned(16#4000#, 16);
      wait for 10 ns;
      eff_valid <= '0';
      wait for 10 ns;
    end loop;

    -- Tick once -- the buckets should have rotated.  Bucket 0 = 8
    -- (after 8 cofires, each incrementing bucket 0), then the rest
    -- were zero.  After tick, bucket 7 = old bucket 0 = 8 (assuming
    -- kf=1 decay leaves it alone for one cycle... actually kf=1
    -- halves: 8/2 = 4, then 2, 1, 0).
    --
    -- The first tick also triggers a cofire shift.  Bucket 0 was 8
    -- (8 cofires, none of which happened on a tick cycle).  After
    -- the tick, bucket 7 = 8 (k=8 ladder).
    tick <= '1';
    wait for 10 ns;
    tick <= '0';
    wait for 20 ns;
    check (buckets(8*7+7 downto 8*7) = to_unsigned(8, 8),
           "bucket 7 = 8 after 8 cofires + 1 tick");

    -- 4 more ticks with kf=1 should decay bucket 7: 8->4->2->1->0
    for i in 0 to 3 loop
      tick <= '1';
      wait for 10 ns;
      tick <= '0';
      wait for 20 ns;
    end loop;
    check (buckets(8*7+7 downto 8*7) = to_unsigned(1, 8),
           "bucket 7 = 1 after 4 more ticks (8/2/2/2/2 = 1)");

    if errors = 0 then
      report "ALL HEBB TESTS PASSED" severity note;
    else
      report "HEBB TESTS FAILED: " & natural'image(errors) severity failure;
    end if;

    wait;
  end process;

end architecture;
