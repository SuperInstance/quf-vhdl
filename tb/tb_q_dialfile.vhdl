-- tb_q_dialfile.vhdl -- dial file testbench (VHDL-2008)
--
-- Smoke test: verify all 11 dials read back with their default values
-- after a single write/read cycle.  Mirrors tb_dialfile.v.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quf_types.all;

entity tb_q_dialfile is
end entity;

architecture sim of tb_q_dialfile is
  signal clk     : std_logic := '0';
  signal rst_n   : std_logic := '0';
  signal wr      : std_logic := '0';
  signal addr    : unsigned(AIDW-1 downto 0) := (others => '0');
  signal wdata   : dial_word_t := (others => '0');
  signal rd      : std_logic := '0';
  signal rdata   : dial_word_t := (others => '0');
  signal rstb    : std_logic;
  signal eta_f, eta_s, kf, ks, ka, refr, cosmin, p0e, hl : dial_word_t;
  signal thresh  : signed(PW-1 downto 0);
  signal mode    : std_logic;
  signal errors  : natural := 0;
begin

  uut : entity work.q_dialfile
    generic map (DW => PW, ND => NDIALS, AW => AIDW)
    port map (
      clk => clk, rst_n => rst_n,
      i_wr => wr, i_addr => addr, i_wdata => wdata,
      i_rd => rd, o_rdata => rdata, o_rstb => rstb,
      o_eta_f => eta_f, o_eta_s => eta_s, o_kf => kf, o_ks => ks, o_ka => ka,
      o_thresh => thresh, o_refr => refr, o_cosmin => cosmin, o_p0e => p0e,
      o_mode => mode, o_hl => hl
    );

  -- Clock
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
    wr <= '0'; rd <= '0';
    wait for 25 ns;
    rst_n <= '1';
    wait for 20 ns;

    -- Read back all dials via fan-out
    rd <= '1';
    wait for 20 ns;
    rd <= '0';

    check (eta_f = to_unsigned(16#0040#, 16),  "ETA_F default 0x0040");
    check (eta_s = to_unsigned(16#0010#, 16),  "ETA_S default 0x0010");
    check (kf    = to_unsigned(16#0001#, 16),  "KF default 0x0001");
    check (ks    = to_unsigned(16#0001#, 16),  "KS default 0x0001");
    check (ka    = to_unsigned(16#0004#, 16),  "KA default 0x0004");
    check (thresh = to_signed(16#4000#, 16),   "THRESH default 0x4000 (signed)");
    check (refr  = to_unsigned(16#0001#, 16),  "REFR default 0x0001");
    check (cosmin= to_unsigned(16#0080#, 16),  "COS_MIN default 0x0080");
    check (p0e   = to_unsigned(16#0001#, 16),  "P0E default 0x0001");
    check (mode  = '0',                         "MODE default 0 (ladder)");
    check (hl    = to_unsigned(16#0008#, 16),  "HL default 0x0008");

    -- Write a dial and read it back
    wr <= '1'; addr <= to_unsigned(0, AIDW); wdata <= to_unsigned(16#BEEF#, 16);
    wait for 10 ns;
    wr <= '0';
    wait for 20 ns;
    rd <= '1'; addr <= to_unsigned(0, AIDW);
    wait for 20 ns;
    rd <= '0';
    check (eta_f = to_unsigned(16#BEEF#, 16),  "ETA_F after write 0xBEEF");

    if errors = 0 then
      report "ALL DIAL TESTS PASSED" severity note;
    else
      report "DIAL TESTS FAILED: " & natural'image(errors) severity failure;
    end if;

    wait;
  end process;

end architecture;
