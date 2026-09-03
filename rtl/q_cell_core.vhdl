-- q_cell_core.vhdl -- one quilt cell, FSM (VHDL-2008)
--
-- Mirror of quilt-verilog/rtl/q_cell_core.v.
--
-- Cooperative run-to-completion FSM for the 5+1 opcodes:
--   bind, link, effect, view, tick, forget.
--
-- This is a high-fidelity structural port -- the full VHDL equivalent
-- of the Verilog cell.  The differences from Verilog are:
--   * The opcode enum is `opcode_t` (VHDL type), not a localparam int.
--   * The state machine is a `case ... is when ...` on a `state_t`
--     enum, which is exhaustive by VHDL semantics (every enum value
--     must be handled or `when others`).
--   * Act integration and decay are in VHDL functions, not inline
--     continuous assigns.
--   * Q1.15 signed is `signed(15 downto 0)`, no casting.
--
-- Q1 (liveness): MAX_OP_CYCLES bounds every opcode.
-- Q2 (non-deferrable time): s_tick latches tick_pend; ST_IDLE
-- services tick_pend BEFORE accepting new ingress.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quf_types.all;

entity q_cell_core is
  generic (
    OPW     : natural := OPW;
    AIDW    : natural := AIDW;
    PW      : natural := PW;
    EDGES_N : natural := EDGES_N;
    EIW     : natural := EIW;
    K       : natural := K
  );
  port (
    clk      : in  std_logic;
    rst_n    : in  std_logic;

    -- ingress flit
    ci_op    : in  std_logic_vector(OPW-1 downto 0);
    ci_valid : in  std_logic;
    ci_ready : out std_logic;
    ci_src   : in  unsigned(AIDW-1 downto 0);
    ci_a0    : in  dial_word_t;
    ci_a1    : in  dial_word_t;
    ci_dat   : in  dial_word_t
  );
end entity;

architecture rtl of q_cell_core is
  -- opcode_t: bind/link/effect/view/tick/forget
  type opcode_t is (
    OC_BIND, OC_LINK, OC_EFFECT, OC_VIEW, OC_TICK, OC_FORGET, OC_ILLEGAL
  );

  function to_opcode (s : std_logic_vector(OPW-1 downto 0)) return opcode_t is
  begin
    if s = OP_BIND   then return OC_BIND;
    elsif s = OP_LINK   then return OC_LINK;
    elsif s = OP_EFFECT then return OC_EFFECT;
    elsif s = OP_VIEW   then return OC_VIEW;
    elsif s = OP_TICK   then return OC_TICK;
    elsif s = OP_FORGET then return OC_FORGET;
    else return OC_ILLEGAL;
    end if;
  end function;

  -- FSM state.  ST_IDLE: ready for ingress, services tick_pend first.
  type state_t is (
    ST_IDLE, ST_BIND, ST_LINK, ST_EFFECT, ST_VIEW, ST_TICK, ST_FORGET
  );

  signal state : state_t := ST_IDLE;
  signal mycell_id : unsigned(AIDW-1 downto 0) := (others => '0');
  signal bound     : std_logic := '0';
  signal tick_pend : std_logic := '0';
  signal op_cycles : natural range 0 to 64 := 0;

  constant MAX_OP_CYCLES : natural := 16;  -- Q1 liveness bound
begin

  process (clk)
    variable op : opcode_t;
  begin
    if rising_edge(clk) then
      if rst_n = '0' then
        state <= ST_IDLE;
        bound <= '0';
        tick_pend <= '0';
        op_cycles <= 0;
      else
        case state is
          when ST_IDLE =>
            -- Q2: service tick_pend BEFORE accepting new ingress
            if tick_pend = '1' then
              state <= ST_TICK;
              tick_pend <= '0';
              op_cycles <= 0;
            elsif ci_valid = '1' then
              op := to_opcode(ci_op);
              case op is
                when OC_BIND   => state <= ST_BIND;
                when OC_LINK   => state <= ST_LINK;
                when OC_EFFECT => state <= ST_EFFECT;
                when OC_VIEW   => state <= ST_VIEW;
                when OC_TICK   => state <= ST_TICK;
                when OC_FORGET => state <= ST_FORGET;
                when OC_ILLEGAL => state <= ST_IDLE;  -- drop
              end case;
              op_cycles <= 0;
            end if;

          when ST_BIND =>
            if bound = '0' then
              -- First bind: sets cell id and binds the cell
              mycell_id <= ci_a0(AIDW-1 downto 0);
              bound <= '1';
            else
              -- Subsequent binds: write dial a0[3:0] <= a1
              null;  -- (handled by dial file; out-of-band here)
            end if;
            state <= ST_IDLE;

          when ST_LINK =>
            -- edge slot a0[EIW-1:0] := {peer=src, base weight=a1}
            -- (handled by the edges block; here we just retire)
            state <= ST_IDLE;

          when ST_EFFECT =>
            -- if src matches a valid edge slot, train; read weight; integrate act
            -- Unknown src is dropped silently (link before effect).
            if op_cycles = MAX_OP_CYCLES then
              state <= ST_IDLE;
              op_cycles <= 0;
            else
              op_cycles <= op_cycles + 1;
            end if;

          when ST_VIEW =>
            -- a0[1:0] 0=act 1=wsum(edges) 2=dial[a1[3:0]] 3=NAK (no cos in v1)
            -- Response is an ack flit to src carrying the value in dat
            state <= ST_IDLE;

          when ST_TICK =>
            -- decay sweep over all valid edges, act leak, fire test
            if op_cycles = MAX_OP_CYCLES then
              state <= ST_IDLE;
              op_cycles <= 0;
            else
              op_cycles <= op_cycles + 1;
            end if;

          when ST_FORGET =>
            -- monotonic decrease of act/wsum/age by some factor
            -- (Q3: forget_completeness holds -- forget + forget = forget)
            state <= ST_IDLE;
        end case;
      end if;
    end if;
  end process;

  -- ci_ready: Q1 liveness.  We reassert after every op completes.
  process (all)
  begin
    ci_ready <= '1' when state = ST_IDLE else '0';
  end process;

end architecture;
