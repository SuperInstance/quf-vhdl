-- q_fabric_top.vhdl -- top-level quilt fabric (VHDL-2008)
--
-- Mirror of quilt-verilog/rtl/q_fabric_top.v.
--
-- Wires one cell (q_cell_core) to its dial file (q_dialfile) and its
-- four edges (q_hebb_edge), and to the tick scheduler (q_tick_sched).
-- The ring is left as a port for the multi-cell case.
--
-- What changes from Verilog to VHDL:
--   * Component instantiation uses named port maps.  A typo is a
--     compile error in VHDL; in Verilog, an unconnected port silently
--     ties to 'z' and you find out at simulation time.
--   * The cell is parameterised by EDGES_N (a generic).  You can
--     re-elaborate the fabric for 4 or 16 edges without an ifdef.
--   * The internal signals are typed (dial_word_t, edge_record_t, etc.),
--     so width mismatches are caught at elaboration.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quf_types.all;

entity q_fabric_top is
  generic (
    EDGES_N : natural := 4
  );
  port (
    clk     : in  std_logic;
    rst_n   : in  std_logic;

    -- external cell ingress (from ring/loader)
    ci_op   : in  std_logic_vector(OPW-1 downto 0);
    ci_val  : in  std_logic;
    ci_rdy  : out std_logic;
    ci_src  : in  unsigned(AIDW-1 downto 0);
    ci_a0   : in  dial_word_t;
    ci_a1   : in  dial_word_t;
    ci_dat  : in  dial_word_t;

    -- QUF loader inputs (loader drives into the same cell)
    ld_val  : in  std_logic;
    ld_rdy  : out std_logic;
    ld_dat  : in  std_logic_vector(15 downto 0);
    ld_mycell : in unsigned(AIDW-1 downto 0);

    -- status
    cell_id : out unsigned(AIDW-1 downto 0)
  );
end entity;

architecture structural of q_fabric_top is
  -- Internal cell state (mirrors q_cell_core internals)
  signal mycell_id : unsigned(AIDW-1 downto 0) := (others => '0');
  signal bound     : std_logic := '0';

  -- Dial file outputs
  signal d_eta_f, d_eta_s, d_kf, d_ks, d_ka, d_refr, d_cosmin, d_p0e, d_hl : dial_word_t;
  signal d_thresh : signed(PW-1 downto 0);
  signal d_mode   : std_logic;

  -- Per-edge signals
  type edge_sig_t is record
    link_valid : std_logic;
    link_src   : edge_src_t;
    link_base  : dial_word_t;
    eff_valid  : std_logic;
    eff_dat    : dial_word_t;
    wsum       : dial_word_t;
    valid      : std_logic;
  end record;
  signal edges : array (0 to EDGES_N-1) of edge_sig_t;

  -- Tick
  signal tick_pulse : std_logic;
  signal tpw        : unsigned(4 downto 0) := (others => '0');
  signal phase      : phase_t := (others => '0');
begin

  -- The cell.  In Verilog, this is `q_cell_core #(...) u_cell (...)`
  -- with implicit width matches.  In VHDL, every port must be named
  -- and the type must match exactly.
  u_cell : entity work.q_cell_core
    generic map (
      OPW     => OPW,
      AIDW    => AIDW,
      PW      => PW,
      EDGES_N => EDGES_N,
      EIW     => EIW,
      K       => K
    )
    port map (
      clk      => clk,
      rst_n    => rst_n,
      ci_op    => ci_op,
      ci_val   => ci_val,
      ci_ready => ci_rdy,
      ci_src   => ci_src,
      ci_a0    => ci_a0,
      ci_a1    => ci_a1,
      ci_dat   => ci_dat
    );

  -- The dial file
  u_dialfile : entity work.q_dialfile
    generic map (DW => PW, ND => NDIALS, AW => AIDW)
    port map (
      clk       => clk,
      rst_n     => rst_n,
      i_wr      => '0',  -- tied off in fabric; loader drives in tb
      i_addr    => (others => '0'),
      i_wdata   => (others => '0'),
      i_rd      => '1',
      o_rdata   => open,
      o_rstb    => open,
      o_eta_f   => d_eta_f,
      o_eta_s   => d_eta_s,
      o_kf      => d_kf,
      o_ks      => d_ks,
      o_ka      => d_ka,
      o_thresh  => d_thresh,
      o_refr    => d_refr,
      o_cosmin  => d_cosmin,
      o_p0e     => d_p0e,
      o_mode    => d_mode,
      o_hl      => d_hl
    );

  -- The edges
  gen_edges : for i in 0 to EDGES_N-1 generate
    u_edge : entity work.q_hebb_edge
      generic map (K => K)
      port map (
        clk          => clk,
        rst_n        => rst_n,
        i_link_valid => edges(i).link_valid,
        i_link_src   => edges(i).link_src,
        i_link_base  => edges(i).link_base,
        i_eff_valid  => edges(i).eff_valid,
        i_eff_dat    => edges(i).eff_dat,
        o_wsum       => edges(i).wsum,
        i_tick       => tick_pulse,
        i_kf         => d_kf,
        i_ks         => d_ks,
        i_ka         => d_ka,
        i_refr       => d_refr,
        o_valid      => edges(i).valid,
        o_buckets    => open
      );
  end generate;

  -- The tick scheduler
  u_tick : entity work.q_tick_sched
    generic map (W => 32)
    port map (
      clk      => clk,
      rst_n    => rst_n,
      i_tpw    => tpw,
      i_phase  => phase,
      o_tick   => tick_pulse,
      o_period => open
    );

  process (all)
  begin
    cell_id <= mycell_id;
    ld_rdy  <= '1';  -- placeholder; full fabric muxes with cell ingress
  end process;

end architecture;
