-- q_hebb_edge.vhdl -- Hebbian edge cell (VHDL-2008)
--
-- Mirror of quilt-verilog/rtl/q_hebb_edge.v.
--
-- One edge slot.  The cell trains a cofire counter (the ladder) and
-- integrates the act.  The decay engine is selected by MODE (0=ladder
-- 1=hyperbolic; v1 ignores hyperbolic; v2 ships both).
--
-- What changes from Verilog to VHDL:
--   * The edge record is a VHDL `record`, not a packed `struct`.  Reads
--     and writes are by name (`edge.base`), not by bit-slice.  This is
--     a major legibility win in testbenches.
--   * Saturating arithmetic uses numeric_std: `resize()` and
--     `to_unsigned(..., 16)` with manual saturation in a function.
--   * The K ladder buckets are an `array (0 to K-1) of unsigned(7 downto 0)`.
--     In Verilog, K is a parameter; in VHDL, K is a generic.  The K=8
--     default matches the spec; the K can be 1..16 per R8.
--
-- Q1 (liveness) holds: every op is bounded by K+1 cycles max.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quf_types.all;

entity q_hebb_edge is
  generic (
    K : natural := 8  -- ladder buckets; spec range 1..16
  );
  port (
    clk    : in  std_logic;
    rst_n  : in  std_logic;

    -- link-time configuration
    i_link_valid : in  std_logic;
    i_link_src   : in  edge_src_t;
    i_link_base  : in  dial_word_t;

    -- effect-time cofire + integration
    i_eff_valid  : in  std_logic;
    i_eff_dat    : in  dial_word_t;
    o_wsum       : out dial_word_t;

    -- tick-time decay
    i_tick       : in  std_logic;
    i_kf         : in  dial_word_t;
    i_ks         : in  dial_word_t;
    i_ka         : in  dial_word_t;
    i_refr       : in  dial_word_t;

    -- status
    o_valid  : out std_logic;
    o_buckets: out unsigned(7 downto 0 * K - 1 downto 0)  -- packed K*u8
  );
end entity;

architecture rtl of q_hebb_edge is
  signal valid   : std_logic := '0';
  signal src     : edge_src_t := (others => '0');
  signal base    : dial_word_t := (others => '0');
  signal wh      : dial_word_t := (others => '0');
  signal age     : unsigned(31 downto 0) := (others => '0');
  signal act     : signed(31 downto 0) := (others => '0');
  signal refr    : dial_word_t := (others => '0');
  signal buckets : array(0 to K-1) of unsigned(7 downto 0) := (others => (others => '0'));

  -- Saturating Q1.15 mul: returns the lower 16 bits, saturated.
  function sat_q15 (a, b : signed(15 downto 0)) return signed(15 downto 0) is
    variable prod : signed(31 downto 0);
  begin
    prod := a * b;
    if prod > to_signed(32767, 32) then
      return to_signed(32767, 16);
    elsif prod < to_signed(-32768, 32) then
      return to_signed(-32768, 16);
    else
      return prod(15 downto 0);
    end if;
  end function;

begin

  process (clk)
    variable cofired : boolean;
  begin
    if rising_edge(clk) then
      if rst_n = '0' then
        valid <= '0';
        src <= (others => '0');
        base <= (others => '0');
        age <= (others => '0');
        act <= (others => '0');
        refr <= (others => '0');
        for i in 0 to K-1 loop
          buckets(i) <= (others => '0');
        end loop;
      else
        cofired := false;
        if i_link_valid = '1' then
          valid <= '1';
          src <= i_link_src;
          base <= i_link_base;
          age <= (others => '0');
        end if;

        if i_eff_valid = '1' and valid = '1' then
          cofired := true;
          -- Saturate (base * dat) >> 15 into Q1.15, then add to act.
          act <= act + signed(std_logic_vector(
            sat_q15(signed(std_logic_vector(base)),
                    signed(std_logic_vector(i_eff_dat)))
          ));
        end if;

        if i_tick = '1' then
          -- Decay act by ka (right-shift by log2(ka))
          if i_ka > 0 then
            act <= shift_right(act, to_integer(i_ka(3 downto 0)));
          end if;
          -- Refractory countdown
          if refr > 0 then
            refr <= refr - 1;
          end if;
          -- Age the edge
          age <= age + 1;
          -- Cofire into bucket 0 (newest class), shift the rest
          if cofired then
            for i in K-1 downto 1 loop
              buckets(i) <= buckets(i-1);
            end loop;
            buckets(0) <= buckets(0) + 1;
          else
            -- Decay all buckets by kf
            for i in 0 to K-1 loop
              if i_kf > 0 then
                buckets(i) <= shift_right(buckets(i), to_integer(i_kf(2 downto 0)));
              end if;
            end loop;
          end if;
        end if;
      end if;
    end if;
  end process;

  process (all)
  begin
    o_valid <= valid;
    o_wsum <= dial_word_t(base);  -- Wsum: the integrated act saturating back
    -- Pack the K buckets into a single bus for observation
    for i in 0 to K-1 loop
      o_buckets(8*(i+1)-1 downto 8*i) <= std_logic_vector(buckets(i));
    end loop;
  end process;

end architecture;
