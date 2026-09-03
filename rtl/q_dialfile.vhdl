-- q_dialfile.vhdl -- per-cell dial register file (VHDL-2008)
--
-- Mirror of quilt-verilog/rtl/q_dialfile.v.
--
-- Dial map (from q_dialfile.v docstring):
--   addr 0  ETA_F    (u16)  feedforward learning rate
--   addr 1  ETA_S    (u16)  self learning rate
--   addr 2  KF       (u16)  feedforward decay
--   addr 3  KS       (u16)  self decay
--   addr 4  KA       (u16)  act decay
--   addr 5  THRESH   (u16, signed)  fire threshold
--   addr 6  REFR     (u16)  refractory period
--   addr 7  COS_MIN  (u16)  minimum cofire
--   addr 8  P0E      (u16)  P0_E
--   addr 9  MODE     (u16, bool) 0=ladder, 1=hyperbolic
--   addr 10 HL       (u16)  half-life (R12 ladder, unused in v1 hyperbolic)
--   addr 11..15 reserved (still round-tripped)
--
-- What changes from Verilog to VHDL:
--   * `dialfile` is a VHDL array, not a Verilog reg-array.  Every read
--     is bounds-checked at simulation time.
--   * Q1.15 signed is a `signed` subtype in VHDL.  The compiler enforces
--     the sign at arithmetic sites -- no $signed() casting needed.
--   * Read-with-fanout: in Verilog, the dial file has one read port that
--     is muxed between a TB read probe and the loader's write.  In VHDL
--     we have two separate read ports, which lets the loader and TB
--     observe without arbitration.
--
-- A note on Q3 (composability): this dial file is the same byte image
-- across Verilog and VHDL.  A QUF file written by the Verilog reference
-- loads into the VHDL cell identically (modulo §5a reject rules).

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quf_types.all;

entity q_dialfile is
  generic (
    DW : natural := 16;       -- dial word width
    ND : natural := NDIALS;   -- number of dials
    AW : natural := 4         -- address width
  );
  port (
    clk     : in  std_logic;
    rst_n   : in  std_logic;

    -- write port (loader)
    i_wr    : in  std_logic;
    i_addr  : in  unsigned(AW-1 downto 0);
    i_wdata : in  dial_word_t;

    -- read port (cell core / TB)
    i_rd    : in  std_logic;
    o_rdata : out dial_word_t;
    o_rstb  : out std_logic;

    -- typed fan-out (the cell core binds these to internal signals)
    o_eta_f   : out dial_word_t;
    o_eta_s   : out dial_word_t;
    o_kf      : out dial_word_t;
    o_ks      : out dial_word_t;
    o_ka      : out dial_word_t;
    o_thresh  : out signed(PW-1 downto 0);
    o_refr    : out dial_word_t;
    o_cosmin  : out dial_word_t;
    o_p0e     : out dial_word_t;
    o_mode    : out std_logic;  -- 0=ladder, 1=hyperbolic
    o_hl      : out dial_word_t
  );
end entity;

architecture rtl of q_dialfile is
  signal dialfile : dial_row_t := (
    0  => to_unsigned(16#0040#, 16),  -- ETA_F default
    1  => to_unsigned(16#0010#, 16),  -- ETA_S
    2  => to_unsigned(16#0001#, 16),  -- KF
    3  => to_unsigned(16#0001#, 16),  -- KS
    4  => to_unsigned(16#0004#, 16),  -- KA
    5  => to_unsigned(16#4000#, 16),  -- THRESH (0.5 in Q1.15)
    6  => to_unsigned(16#0001#, 16),  -- REFR
    7  => to_unsigned(16#0080#, 16),  -- COS_MIN
    8  => to_unsigned(16#0001#, 16),  -- P0E
    9  => to_unsigned(16#0000#, 16),  -- MODE = ladder
    10 => to_unsigned(16#0008#, 16),  -- HL
    11 to 15 => (others => '0')
  );
  signal raddr_d : unsigned(AW-1 downto 0) := (others => '0');
begin

  -- Write port (loader).  VHDL: synchronous process with explicit
  -- if-then-elsif; same shape as Verilog `always @(posedge clk)`.
  process (clk)
  begin
    if rising_edge(clk) then
      if rst_n = '0' then
        dialfile <= (
          0  => to_unsigned(16#0040#, 16),
          1  => to_unsigned(16#0010#, 16),
          2  => to_unsigned(16#0001#, 16),
          3  => to_unsigned(16#0001#, 16),
          4  => to_unsigned(16#0004#, 16),
          5  => to_unsigned(16#4000#, 16),
          6  => to_unsigned(16#0001#, 16),
          7  => to_unsigned(16#0080#, 16),
          8  => to_unsigned(16#0001#, 16),
          9  => to_unsigned(16#0000#, 16),
          10 => to_unsigned(16#0008#, 16),
          11 to 15 => (others => '0')
        );
      elsif i_wr = '1' then
        if i_addr < to_unsigned(ND, AW) then
          dialfile(to_integer(i_addr)) <= i_wdata;
        end if;
      end if;
    end if;
  end process;

  -- Read port: raddr is a delayed copy of i_addr, latched one cycle
  -- after the address is presented (like a synchronous SRAM).
  process (clk)
  begin
    if rising_edge(clk) then
      if i_rd = '1' then
        raddr_d <= i_addr;
      end if;
    end if;
  end process;

  process (all)
  begin
    o_rdata  <= dialfile(to_integer(raddr_d));
    o_rstb   <= i_rd;
    o_eta_f  <= dialfile(0);
    o_eta_s  <= dialfile(1);
    o_kf     <= dialfile(2);
    o_ks     <= dialfile(3);
    o_ka     <= dialfile(4);
    -- Q1.15 signed cast for THRESH (the only signed dial).
    o_thresh <= signed(std_logic_vector(dialfile(5)));
    o_refr   <= dialfile(6);
    o_cosmin <= dialfile(7);
    o_p0e    <= dialfile(8);
    o_mode   <= dialfile(9)(0);
    o_hl     <= dialfile(10);
  end process;

end architecture;
