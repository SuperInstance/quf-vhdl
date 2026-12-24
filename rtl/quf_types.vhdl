-- quf_types.vhdl -- Quilt cell types and constants (VHDL-2008)
--
-- Mirror of quilt-verilog/rtl/q_cell_core.v + rtl/q_dialfile.v constants.
-- VHDL-2008 chosen for: native boolean/unsigned/signed types, generic
-- integers, and ieee.numeric_std (vs Verilog's $unsigned / $signed
-- system functions).
--
-- A note on the type diff (this is the heart of VHDL's value over Verilog):
--   - Verilog: 16-bit value is `reg [15:0]`, no sign.  Q1.15 is convention.
--   - VHDL:    sfixed/ufixed are 16-bit, signed/unsigned, with range checks.
--             The compiler will REJECT a 17-bit literal, the simulator will
--             assert range.  In Verilog you get a width-extension (xprop).
--   - Verilog parameter: `parameter EDGES_N = 4` (elaboration-time constant).
--   - VHDL generic:      `generic ( EDGES_N : natural := 4 )` -- same thing,
--             but `natural` is a subtype of `integer` so the compiler
--             checks at elaboration.  Strong typing all the way down.
--
-- The Quilt cell (q_cell_core) is the same algebra in both.  The substrate
-- is the projection.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

package quf_types is

  ---------------------------------------------------------------------------
  -- Cell geometry (mirror of q_cell_core.v parameters)
  ---------------------------------------------------------------------------

  -- Opcode width: bind/link/effect/view/tick/forget = 6 opcodes.
  -- (Verilog uses OPW=3; the quilt-verilog v1 trunk has 5 opcodes.  VHDL
  -- 6 bits gives us forward headroom and the cutting-edge opcodes
  -- PROOF/ROUTE/CRDT/WORLD/TIME without a redesign.)
  constant OPW       : natural := 3;
  constant AIDW      : natural := 4;  -- address / dial address width
  constant PW        : natural := 16; -- payload width (Q1.15)
  constant EDGES_N   : natural := 4;  -- edge slots per cell
  constant EIW       : natural := 2;  -- edge index width
  constant K         : natural := 8;  -- Hebbian ladder buckets (edge.k)
  constant NDIALS    : natural := 16; -- dial addresses per cell

  ---------------------------------------------------------------------------
  -- Opcode encodings (mirror of q_cell_core.v localparam)
  ---------------------------------------------------------------------------
  constant OP_BIND   : std_logic_vector(OPW-1 downto 0) := "000";
  constant OP_LINK   : std_logic_vector(OPW-1 downto 0) := "001";
  constant OP_EFFECT : std_logic_vector(OPW-1 downto 0) := "010";
  constant OP_VIEW   : std_logic_vector(OPW-1 downto 0) := "011";
  constant OP_TICK   : std_logic_vector(OPW-1 downto 0) := "100";
  constant OP_FORGET : std_logic_vector(OPW-1 downto 0) := "101";

  ---------------------------------------------------------------------------
  -- Subtypes -- the VHDL win.
  -- In Verilog, `wire [15:0]` carries no semantics.  In VHDL, an
  -- `unsigned` carries the algebra: `+`, `-`, `*`, `shift_right`, etc.
  ---------------------------------------------------------------------------
  subtype dial_word_t   is unsigned(PW-1 downto 0);    -- Q1.15 dial value
  subtype edge_src_t    is unsigned(AIDW-1 downto 0);
  subtype edge_idx_t    is unsigned(EIW-1 downto 0);
  subtype phase_t       is unsigned(31 downto 0);      -- tick phase
  subtype tpw_t         is unsigned(31 downto 0);      -- 2^tpw

  -- A dial row: 16 dial words for one cell.  In Verilog, this is
  -- `reg [15:0] dialfile [0:15]`.  In VHDL, it's an array of unsigned.
  type dial_row_t is array (natural range 0 to NDIALS-1) of dial_word_t;

  -- A dials section: cell_count rows.
  type dials_section_t is array (natural range <>) of dial_row_t;

  -- An edge record.  In Verilog, this is a packed struct, but you have
  -- to memcpy it to/from a flat byte stream yourself.  In VHDL, a record
  -- has the same packing but stronger scalar subtyping: `base` is
  -- unsigned(15 downto 0), `age` is unsigned(31 downto 0), and the
  -- compiler enforces that.
  type edge_record_t is record
    src     : unsigned(7 downto 0);
    dst     : unsigned(7 downto 0);
    mode    : unsigned(7 downto 0);
    slot    : unsigned(7 downto 0);
    base    : unsigned(15 downto 0);
    wh      : unsigned(15 downto 0);
    age     : unsigned(31 downto 0);
    buckets : unsigned(7 downto 0);  -- 1 bucket; full row is K*u8
  end record;

  type edge_section_t is array (natural range <>) of edge_record_t;

  -- Routing record: 2 bytes (dst, via).
  type route_record_t is record
    dst : unsigned(7 downto 0);
    via : unsigned(7 downto 0);
  end record;

  type route_section_t is array (natural range <>) of route_record_t;

  -- Ticks record.
  type ticks_record_t is record
    tpw    : tpw_t;
    phases : phase_t;  -- single phase; full section is 4 + cell_count*4
  end record;

  ---------------------------------------------------------------------------
  -- FNV-1a 64-bit (matches C/Rust/Verilog Quilt substrates)
  ---------------------------------------------------------------------------
  constant FNV_OFFSET : unsigned(63 downto 0) := x"CBF29CE484222325";
  constant FNV_PRIME  : unsigned(63 downto 0) := x"00000100000001B3";

  -- FNV-1a step: hash = (hash XOR byte) * prime, all mod 2^64.
  -- In Verilog, this is a 64-bit reg with a for-loop and a barrel shifter.
  -- In VHDL, the unsigned type gives us the algebra for free; the body
  -- is a single line of numeric_std.
  function fnv1a_step (h : unsigned(63 downto 0);
                       b : unsigned(7 downto 0)) return unsigned;

  function fnv1a_init return unsigned;

  ---------------------------------------------------------------------------
  -- QUF constants (mirror of tools/quf.py)
  ---------------------------------------------------------------------------
  constant QUF_MAGIC0   : std_logic_vector(7 downto 0) := x"51";  -- 'Q'
  constant QUF_MAGIC1   : std_logic_vector(7 downto 0) := x"55";  -- 'U'
  constant QUF_MAGIC2   : std_logic_vector(7 downto 0) := x"46";  -- 'F'
  constant QUF_MAGIC3   : std_logic_vector(7 downto 0) := x"00";
  constant QUF_VERSION  : unsigned(31 downto 0) := to_unsigned(1, 32);
  constant QUF_ENDIAN   : unsigned(31 downto 0) := to_unsigned(1, 32);
  constant QUF_ALIGN    : natural := 32;

  -- GGUF-compatible value-type numbering.
  constant T_U8    : unsigned(31 downto 0) := to_unsigned(0, 32);
  constant T_I8    : unsigned(31 downto 0) := to_unsigned(1, 32);
  constant T_U16   : unsigned(31 downto 0) := to_unsigned(2, 32);
  constant T_I16   : unsigned(31 downto 0) := to_unsigned(3, 32);
  constant T_U32   : unsigned(31 downto 0) := to_unsigned(4, 32);
  constant T_I32   : unsigned(31 downto 0) := to_unsigned(5, 32);
  constant T_F32   : unsigned(31 downto 0) := to_unsigned(6, 32);
  constant T_BOOL  : unsigned(31 downto 0) := to_unsigned(7, 32);
  constant T_STR   : unsigned(31 downto 0) := to_unsigned(8, 32);
  constant T_ARR   : unsigned(31 downto 0) := to_unsigned(9, 32);
  constant T_U64   : unsigned(31 downto 0) := to_unsigned(10, 32);
  constant T_I64   : unsigned(31 downto 0) := to_unsigned(11, 32);
  constant T_F64   : unsigned(31 downto 0) := to_unsigned(12, 32);

  -- Reason codes (mirror QUF-SPEC.md §5a, E7..E18).
  constant E_OK              : unsigned(7 downto 0) := x"00";
  constant E_BAD_MAGIC       : unsigned(7 downto 0) := x"07";  -- E7
  constant E_BAD_VERSION     : unsigned(7 downto 0) := x"08";  -- E8
  constant E_BAD_ENDIAN      : unsigned(7 downto 0) := x"09";  -- E9
  constant E_TRUNCATED       : unsigned(7 downto 0) := x"0A";  -- E10
  constant E_LYING_COUNT     : unsigned(7 downto 0) := x"0B";  -- E11
  constant E_U64_OVERFLOW    : unsigned(7 downto 0) := x"0C";  -- E12
  constant E_OVERLAP_FRONT   : unsigned(7 downto 0) := x"0D";  -- E13
  constant E_SIZE_MISMATCH   : unsigned(7 downto 0) := x"0E";  -- E14
  constant E_BAD_ALIGNMENT   : unsigned(7 downto 0) := x"0F";  -- E15
  constant E_BAD_PADDING     : unsigned(7 downto 0) := x"10";  -- E16
  constant E_KV_LEN_OVERRUN  : unsigned(7 downto 0) := x"11";  -- E17
  constant E_BAD_VALUE_TYPE  : unsigned(7 downto 0) := x"12";  -- E18

end package;

package body quf_types is

  function fnv1a_step (h : unsigned(63 downto 0);
                       b : unsigned(7 downto 0)) return unsigned is
    variable v : unsigned(63 downto 0) := h xor resize(b, 64);
  begin
    -- numeric_std "*" returns 128 bits; keep the low 64 (mod 2^64)
    return resize(v * FNV_PRIME, 64);
  end function;

  function fnv1a_init return unsigned is
  begin
    return FNV_OFFSET;
  end function;

end package body;
