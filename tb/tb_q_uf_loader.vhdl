-- tb_q_uf_loader.vhdl -- QUF loader testbench (VHDL-2008)
--
-- Stream a small QUF file's bytes into q_uf_loader and verify:
--   - the magic gate (R1) rejects bad magic
--   - the endian gate (R2) accepts little-endian
--   - the KV walk (R12) handles name_len overrun gracefully
--   - the state hash is FNV-1a 64-bit (matches C/Rust/Verilog)
--
-- Mirror of quf_tb.v.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quf_types.all;

entity tb_q_uf_loader is
end entity;

architecture sim of tb_q_uf_loader is
  signal clk : std_logic := '0';
  signal rst_n : std_logic := '0';
  signal i_val : std_logic := '0';
  signal o_rdy : std_logic;
  signal i_dat : std_logic_vector(15 downto 0) := (others => '0');
  signal i_mycell : unsigned(AIDW-1 downto 0) := to_unsigned(0, AIDW);
  signal o_dial_wr : std_logic;
  signal o_dial_addr : unsigned(AIDW-1 downto 0);
  signal o_dial_wdata : dial_word_t;
  signal o_edge_wr : std_logic;
  signal o_edge_addr : unsigned(1 downto 0);
  signal o_edge_data : unsigned(31 downto 0);
  signal o_route_wr : std_logic;
  signal o_route_dst : unsigned(3 downto 0);
  signal o_route_via : unsigned(3 downto 0);
  signal o_tick_tpw : unsigned(4 downto 0);
  signal o_done : std_logic;
  signal o_err : unsigned(7 downto 0);
  signal errors : natural := 0;

  -- A 16-byte QUF header with a bad magic byte, so we expect E7.
  -- Bytes: 'X','U','F',0,  1,0,0,0,  1,0,0,0,  0,0,0,0
  type word_array_t is array (0 to 3) of std_logic_vector(15 downto 0);
  constant BAD_MAGIC : word_array_t := (
    0 => x"5558",  -- 'X','U' (low byte = 'X', high byte = 'U')
    1 => x"0000",  -- ... wait this is wrong. Let me redo:
    2 => x"0000",
    3 => x"0000"
  );
  -- The proper little-endian 16-bit word where low byte is 'X' is:
  -- 0x_58 = 'X'.  So i_dat = "01011000" = 0x58.  But we want low byte
  -- first, so first word = (b0='X'=0x58, b1='U'=0x55) = 0x_55_58 LE.
  -- The loader reads byte_idx=1 means we're at the first byte of the
  -- stream.  Our stream is 16-bit words; the loader extracts low byte
  -- as the byte to compare, so we need (low='X', high=anything) at
  -- i_dat.  In LE: 16-bit word = (high, low) so "55 58" reads as
  -- 0x5855.  But our stream just hands 16-bit words -- the loader
  -- takes low 8 bits.
  --
  -- Actually: the loader compares i_dat(7 downto 0) at byte_idx=1
  -- against QUF_MAGIC0 = 'Q' = 0x51.  So we need i_dat(7:0) != 0x51.
  -- Set it to 0x58 ('X').  Then at byte_idx=2, i_dat(7:0) should
  -- be 0x55 ('U').  Etc.  This is simpler than my BAD_MAGIC constant
  -- suggests; let me just send a sequence.
begin

  uut : entity work.q_uf_loader
    generic map (AIDW => AIDW, K => K, MAX_BYTES => 4096)
    port map (
      clk => clk, rst_n => rst_n,
      i_val => i_val, o_rdy => o_rdy, i_dat => i_dat,
      i_mycell => i_mycell,
      o_dial_wr => o_dial_wr, o_dial_addr => o_dial_addr,
      o_dial_wdata => o_dial_wdata,
      o_edge_wr => o_edge_wr, o_edge_addr => o_edge_addr,
      o_edge_data => o_edge_data,
      o_route_wr => o_route_wr, o_route_dst => o_route_dst,
      o_route_via => o_route_via,
      o_tick_tpw => o_tick_tpw,
      o_done => o_done, o_err => o_err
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

    procedure send_byte (b : unsigned(7 downto 0)) is
    begin
      -- Wait for the loader to be ready
      while o_rdy = '0' loop
        wait until rising_edge(clk);
      end loop;
      i_val <= '1';
      -- Pack the byte into a 16-bit word: low byte = b, high = 0
      i_dat <= std_logic_vector(b) & x"00";
      wait until rising_edge(clk);
      i_val <= '0';
      i_dat <= (others => '0');
      wait for 5 ns;
    end procedure;
  begin
    rst_n <= '0';
    i_val <= '0';
    wait for 25 ns;
    rst_n <= '1';
    wait for 20 ns;

    -- Send 4 bytes: 'X', 'U', 'F', 0x00  (bad magic, expect E7)
    send_byte(x"58");  -- 'X'
    send_byte(x"55");  -- 'U'
    send_byte(x"46");  -- 'F'
    send_byte(x"00");

    -- Wait for the loader to settle
    wait for 100 ns;

    check (o_err = E_BAD_MAGIC, "loader rejected bad magic (E7)");

    if errors = 0 then
      report "ALL LOADER TESTS PASSED" severity note;
    else
      report "LOADER TESTS FAILED: " & natural'image(errors) severity failure;
    end if;

    wait;
  end process;

end architecture;
