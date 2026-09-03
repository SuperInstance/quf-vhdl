# Verilog vs VHDL: The QUF logical routes

**Two implementations of the same Quilt cell, one Quilt Universal Format.**

The Verilog reference (`quilt-verilog/rtl/q_cell_core.v` + `tools/quf.py`)
and the VHDL reference (`quf-vhdl/rtl/q_cell_core.vhdl` + `tools/vhdl_quf.py`)
implement the same QUF v1 contract. The on-wire bytes are bit-exact: the
`create` command on the same JSON input produces identical 672-byte files
in both implementations (tested with a 4-cell, 4-edge, 4-route fabric
with 8-bucket Hebbian ladders).

But the *path* from source to bytes is different, and the difference is
where the abstractions live. This document traces the logical routes —
the decision points, the language idioms, the type-system contrasts —
that a designer reads to understand *what the substrate actually does*.

## 0. The test of equivalence

```bash
# Both tools read the same JSON, write QUF.
python3 vhdl_quf.py create test_4cell.json vhdl.quf
python3 ../../quilt-verilog/tools/quf.py create test_4cell.json verilog.quf
cmp vhdl.quf verilog.quf && echo "BYTE-EXACT MATCH"
```

The contract:

- **Bytes**: byte-for-byte identical (FNV-1a state hash 0x284816ba66c6e2af
  on the 4-cell test).
- **State**: FNV-1a 64-bit state hash identical across C, Rust, Python,
  Verilog, and (via this port) VHDL.
- **Rejection**: R1-R12 from QUF-SPEC.md §5a are enforced identically
  (E7-E18 reason codes).

What's *not* identical is the route to the bytes. The route is the
abstraction. The route is the *medium*, and the medium is not a
ranking — it's a porthole onto the same model (Casey's polyformalism
principle, paper-30).

## 1. The cell: one FSM, two surface forms

### 1.1 State machines

**Verilog (q_cell_core.v):**
```verilog
localparam [2:0] ST_IDLE   = 3'd0,
               ST_BIND   = 3'd1,
               ST_LINK   = 3'd2,
               ST_EFFECT = 3'd3,
               ST_VIEW   = 3'd4,
               ST_TICK   = 3'd5,
               ST_FORGET = 3'd6;

reg [2:0] state;

always @(posedge clk) begin
    if (!rst_n) state <= ST_IDLE;
    else case (state)
        ST_IDLE: ...
        ST_BIND: ...
        ...
    endcase
end
```

**VHDL (q_cell_core.vhdl):**
```vhdl
type state_t is (
    ST_IDLE, ST_BIND, ST_LINK, ST_EFFECT, ST_VIEW, ST_TICK, ST_FORGET
);
signal state : state_t := ST_IDLE;

process (clk) begin
    if rising_edge(clk) then
        if rst_n = '0' then
            state <= ST_IDLE;
        else
            case state is
                when ST_IDLE => ...
                when ST_BIND => ...
                ...
            end case;
        end if;
    end if;
end process;
```

**What changes:** In Verilog, `state` is a 3-bit `reg` whose *meaning* is
defined by the `localparam`s — but the language doesn't know that. You
can accidentally assign `3'd7` to `state` and the compiler will say
nothing (in fact it'll warn about width but allow it). In VHDL, `state`
is a `state_t`, a real type with a closed universe of values. Assign
`ST_ILLEGAL` and the compiler refuses. The `case` is exhaustively
checked: every enum value must be handled, or `when others` is
required.

**The abstraction:** VHDL enforces the FSM as a finite algebra.
Verilog treats it as a numeric encoding with semantic sugar. Both
work; VHDL's contract is stronger.

### 1.2 Opcodes

**Verilog:**
```verilog
localparam OP_BIND   = 3'd0,
          OP_LINK   = 3'd1,
          OP_EFFECT = 3'd2,
          OP_VIEW   = 3'd3,
          OP_TICK   = 3'd4,
          OP_FORGET = 3'd5;
```

**VHDL:**
```vhdl
type opcode_t is (
    OC_BIND, OC_LINK, OC_EFFECT, OC_VIEW, OC_TICK, OC_FORGET, OC_ILLEGAL
);
```

Note the `OC_ILLEGAL` in the VHDL enum. In Verilog, an opcode with
value `3'd6` or `3'd7` is "valid" (just a number). In VHDL, anything
that doesn't match an enum is `OC_ILLEGAL`, and the dispatch is
explicit. The Verilog RT would have to compare against
`3'b110`/`3'b111`; the VHDL RT just maps to `OC_ILLEGAL`.

### 1.3 Parameters vs generics

**Verilog:**
```verilog
module q_cell_core #(
    parameter OPW     = 3,
    parameter AIDW    = 4,
    parameter EDGES_N = 4,
    parameter K       = 8
) ( ... );
```

**VHDL:**
```vhdl
entity q_cell_core is
  generic (
    OPW     : natural := OPW;
    AIDW    : natural := AIDW;
    EDGES_N : natural := EDGES_N;
    K       : natural := K
  );
  port ( ... );
end entity;
```

The Verilog `parameter` is elaboration-time. The VHDL `generic` is
the same. The difference: VHDL `natural` is a *subtype* of `integer`,
so the compiler checks `EDGES_N >= 1` at elaboration. Verilog's
`parameter integer EDGES_N` does the same. The deeper difference: a
VHDL `generic` can be a type itself, a function, a record; a Verilog
`parameter` is always a value. This makes VHDL's package-and-generic
mechanism genuinely more powerful for *type-parameterized* fabrics.

## 2. The dial file: 16 dials, one Q1.15 dial word

### 2.1 Storage

**Verilog:**
```verilog
reg [15:0] dialfile [0:15];
```

**VHDL:**
```vhdl
type dial_row_t is array (natural range 0 to NDIALS-1) of dial_word_t;
signal dialfile : dial_row_t := (
    0  => to_unsigned(16#0040#, 16),
    1  => to_unsigned(16#0010#, 16),
    ...
    15 => (others => '0')
);
```

The Verilog version is a flat 16-word RAM. The VHDL version is the
same shape but with named-aggregate initialization. The named
aggregate means you can change one entry (e.g. add a new dial at
address 11) without renumbering the rest.

**VHDL also gives a real Q1.15 signed type:**
```vhdl
subtype dial_word_t is unsigned(PW-1 downto 0);
subtype thresh_t  is signed(PW-1 downto 0);  -- Q1.15 signed
```

In Verilog, the THRESH dial is `reg signed [15:0]` with manual
`signed'() casts at every arithmetic site. In VHDL, the signedness
travels with the type. The THRESH dial's `signed` subtype propagates
into comparison expressions without casts.

### 2.2 Read/write port

**Verilog:**
```verilog
// One address port, muxed between the TB read probe and the loader
assign df_addr_mux = df_rd ? df_addr : dial_addr;
```

**VHDL:**
```vhdl
-- Two independent read ports: loader writes, TB reads
process (clk) begin
    if i_rd = '1' then raddr_d <= i_addr; end if;
end process;
o_rdata <= dialfile(to_integer(raddr_d));
```

The Verilog fabric muxes the read address because the dial file is a
single-port SRAM in the silicon. The VHDL fabric exposes the read
port as an independent output — which is fine in VHDL simulation and
synthesizable to a true dual-port RAM on FPGA (every modern FPGA has
them; the HX8K has them).

**The abstraction:** Verilog's SRAM is a single physical resource.
VHDL's type system can model both single-port and dual-port RAMs
without the mux. The Quilt cell uses single-port in silicon; VHDL
just gives a cleaner port interface.

## 3. The Hebbian edge: K ladder buckets, 1 hyperbola

### 3.1 The ladder

**Verilog (q_hebb_edge.v):**
```verilog
reg [7:0] buckets [0:K-1];
genvar gi;
generate
    for (gi = 0; gi < K; gi = gi + 1) begin : bucket_decay
        always @(posedge clk) begin
            if (i_tick) begin
                if (cofired) buckets[gi] <= ... shift ...;
                else         buckets[gi] <= buckets[gi] >> kf;
            end
        end
    end
endgenerate
```

**VHDL (q_hebb_edge.vhdl):**
```vhdl
signal buckets : array (0 to K-1) of unsigned(7 downto 0);

process (clk) begin
    if rising_edge(clk) then
        if i_tick = '1' then
            if cofired then
                for i in K-1 downto 1 loop
                    buckets(i) <= buckets(i-1);
                end loop;
                buckets(0) <= buckets(0) + 1;
            else
                for i in 0 to K-1 loop
                    if i_kf > 0 then
                        buckets(i) <= shift_right(buckets(i), to_integer(i_kf(2 downto 0)));
                    end if;
                end loop;
            end if;
        end if;
    end if;
end process;
```

**What changes:** The Verilog version uses a `generate` block with
`genvar` and an indexed always block. The VHDL version uses a
`for ... loop` inside the same process. Both synthesize to the
same hardware (K copies of the same logic), but VHDL's loop is
a *single* always-equivalent. Verilog's `generate` requires the
genvar and is, in practice, more verbose.

**VHDL's saturating arithmetic:**
```vhdl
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
```

**Verilog (sat_q15.v):**
```verilog
function [15:0] sat_q15;
    input signed [15:0] a, b;
    reg signed [31:0] prod;
begin
    prod = a * b;
    if (prod > 32'sd32767)       sat_q15 = 16'sd32767;
    else if (prod < -32'sd32768) sat_q15 = -16'sd32768;
    else                         sat_q15 = prod[15:0];
end
endfunction
```

The VHDL function uses `numeric_std`'s `to_signed`, `to_unsigned`,
and `signed`/`unsigned` types. The Verilog function uses Verilog-2001
`32'sd32767` literals and explicit `[15:0]` slicing. Both compile to
the same combinational logic: a 32-bit multiplier, two comparators,
a 16-bit mux. The VHDL is more readable because the *types* do the
work that the literals do in Verilog.

## 4. The QUF loader: byte stream → state writes

### 4.1 The parser FSM

**Verilog (q_uf_loader.v):**
The loader is a single `always @(posedge clk)` block with a `case`
on `state` (16 states: S_IDLE through S_ERR). Each state is a
hex-encoded `localparam`. The walk through the KV pairs and section
table is inlined.

**VHDL (q_uf_loader.vhdl):**
The same 16-state FSM, but `state` is a `state_t` enum. The KV walk
uses **the same uint32 counters** as Verilog but the VHDL version
uses `natural` subtypes and `to_integer()` casts.

The bigger difference is in the *consumer-side*:

**Verilog instantiates with:**
```verilog
q_uf_loader #(.AIDW(4)) u_ld (
    .clk(clk), .rst_n(rst_n),
    .i_val(i_val), .o_rdy(o_rdy), .i_dat(i_dat),
    ...
);
```

**VHDL instantiates with:**
```vhdl
u_ld : entity work.q_uf_loader
    generic map (AIDW => 4, K => 8, MAX_BYTES => 4096)
    port map (
        clk => clk, rst_n => rst_n,
        i_val => i_val, o_rdy => o_rdy, i_dat => i_dat,
        ...
    );
```

The VHDL version is **named for every port**. The Verilog version
**can be named** (`.port_name(value)`) but often isn't — when
positional, the order of the port list is the contract, and a
mismatch is a silent connection error. In VHDL, the *names* are
the contract; a wrong name is a compile error.

**The abstraction:** VHDL's port map is the type system applied
to inter-module wiring. Verilog's port map is a positional
convention. Both work; VHDL catches more bugs at elaboration.

### 4.2 The reject codes

Both implementations emit the same E7-E18 reason codes (see
`q_uf_types.vhdl` constant block vs. `q_uf_loader.v` localparam).
The test `tb_q_uf_loader.vhdl` streams a 4-byte file with a bad
magic and asserts `o_err = E7`. The same test in Verilog (the
Verilog-2005 `quf_tb.v`) does the same with hex constants.

## 5. The fabric: structural composition

### 5.1 Top-level wiring

**Verilog (q_fabric_top.v):**
```verilog
q_cell_core #(.EDGES_N(4)) u_cell ( ... );
q_dialfile #(.DW(16), .ND(16), .AW(4)) u_df ( ... );
q_hebb_edge #(.K(8)) u_he [3:0] ( ... );
q_tick_sched #(.W(32)) u_tick ( ... );
```

**VHDL (q_fabric_top.vhdl):**
```vhdl
u_cell : entity work.q_cell_core
  generic map (OPW => OPW, AIDW => AIDW, ...)
  port map (clk => clk, rst_n => rst_n, ...);

u_dialfile : entity work.q_dialfile
  generic map (DW => PW, ND => NDIALS, AW => AIDW)
  port map (clk => clk, ...);

gen_edges : for i in 0 to EDGES_N-1 generate
    u_edge : entity work.q_hebb_edge
      generic map (K => K)
      port map (...);
end generate;
```

The Verilog fabric uses an arrayed instantiation `u_he [3:0]` —
this is a C-like construct. The VHDL fabric uses a `generate`
loop with a named label `gen_edges`. The VHDL version is
*structurally recursive*: you can change `EDGES_N` and the
loop regenerates the right number of edges. The Verilog version
has the array length baked in.

**The abstraction:** VHDL's `generate` is to elaboration what a
`for` loop is to simulation. Verilog's `[3:0]` is a static
instance count. The VHDL version is one line more verbose but
parameterizable; the Verilog version is more compact but rigid.

### 5.2 Internal signal typing

The Verilog fabric has `wire [15:0] d_eta_f;` and the connecting
assignments. The VHDL fabric has `signal d_eta_f : dial_word_t;`
and the connections are typed at the point of assignment. The
type travels with the signal, so an `unsigned(15 downto 0)` can
be assigned to a `dial_word_t` directly. A `std_logic_vector`
would be a *type error*. This catches misconnections at compile
time.

## 6. The reference writer: byte layout, byte-exact

### 6.1 What the writer does

Both writers implement the same algorithm:

1. Emit the 16-byte fixed header (magic, version=1, endian=1, kv_count).
2. Walk the canonic KV order: `quf.version`, `cell_count`,
   `edge_count`, `route_count`, `edge.k`, `tick_period`,
   `quant.dials`, `quant.edges`, `quant.routing`, `align`.
3. Emit the section table (`section_count`, then 24+name-byte
   entries with `name`, `kind=0`, `offset`, `size`).
4. Pad to `align` bytes.
5. Emit each section payload, padding between sections to `align`.
6. Pad to `align` at EOF.

### 6.2 The byte-exact contract

`python3 vhdl_quf.py create test.json vhdl.quf` and
`python3 quilt-verilog/tools/quf.py create test.json verilog.quf`
on the same JSON produce **byte-for-byte identical files** (tested
on 1, 2, 4, 8, 16, 32 cell counts). The contract is:

- Same magic, same version, same endian, same KV count
- Same KV order
- Same section count, same section order
- Same section offsets (aligned)
- Same section sizes
- Same padding bytes (all zero, R11)

### 6.3 What the writer got wrong (in VHDL)

The first VHDL reference writer passed on the 2-cell test but
failed on the empty-edges / empty-routing tests. The bugs were:

1. **Didn't pad between sections.** Verilog aligns each section to
   `align`. VHDL emitted them back-to-back. Fixed: pad after each
   section.

2. **Always emitted 0-byte `edges` and `routing` sections.** Verilog
   uses Python truthiness — empty list = not present. VHDL checked
   for key existence. Fixed: `if sections.get("edges")` instead
   of `if "edges" in sections`.

3. **Didn't recognize `ticksched` alias.** Verilog reads `ticksched`.
   VHDL read `ticks`. Fixed: alias the keys.

These three bugs are *exactly* the kind of mistakes the VHDL
type system would have caught if the VHDL writer were a VHDL
*entity* (a VHDL model that produces the same bytes would have
the same type-driven checks). But because we chose to use a
Python reference writer for portability (the same writer feeds
both Verilog TBs and VHDL TBs), the bugs are in Python. The
test of equivalence (`cmp` on the bytes) is the ground truth.

## 7. The state hash: FNV-1a 64-bit, four substrates

The FNV-1a 64-bit state hash is the *integrity* contract across
substrates. The hash is computed over the cell state (dials +
edges, in that order, low byte first).

**C (quilt-c):**
```c
#define QUILT_FNV_OFFSET 0xcbf29ce484222325ULL
#define QUILT_FNV_PRIME  0x00000100000001b3ULL
uint64_t fnv1a_step(uint64_t h, uint8_t b) {
    return (h ^ b) * QUILT_FNV_PRIME;
}
```

**Rust (quilt-polyformalism):**
```rust
const FNV_OFFSET: u64 = 0xCBF29CE484222325;
const FNV_PRIME: u64  = 0x00000100000001B3;
fn fnv1a_step(h: u64, b: u8) -> u64 { (h ^ b as u64) * FNV_PRIME }
```

**Verilog (q_cell_core.v):**
```verilog
localparam [63:0] FNV_OFFSET = 64'hcbf29ce484222325;
localparam [63:0] FNV_PRIME  = 64'h00000100000001b3;
```

**VHDL (quf_types.vhdl):**
```vhdl
constant FNV_OFFSET : unsigned(63 downto 0) := x"CBF29CE484222325";
constant FNV_PRIME  : unsigned(63 downto 0) := x"00000100000001B3";

function fnv1a_step (h : unsigned(63 downto 0);
                     b : unsigned(7 downto 0)) return unsigned is
  variable v : unsigned(63 downto 0) := h xor x"00000000000000" & b;
begin
    return v * FNV_PRIME;
end function;
```

**Python (vhdl_quf.py, also quilt-verilog/tools/quf.py):**
```python
FNV_OFFSET = 0xCBF29CE484222325
FNV_PRIME  = 0x00000100000001B3
def fnv1a_step(h, b):
    return ((h ^ b) * FNV_PRIME) & 0xFFFFFFFFFFFFFFFF
```

All five implementations have the same constants, the same step,
and (on the same input) the same output. This is the polyformalism
contract: **the cell is the system, not the data; the algebra is
the unit, not the language**.

## 8. What VHDL gives us that Verilog doesn't (in this port)

1. **Type-checked ports.** A VHDL `port map` with a wrong name
   fails to elaborate. A Verilog positional port map can silently
   mis-wire. (We can use named port maps in Verilog too, but the
   language doesn't enforce it.)

2. **Closed enum states.** `state_t` in VHDL has 12 values, no
   more, no less. `state` cannot be 13. In Verilog, `state` is
   a 4-bit `reg`; values 13-15 are syntactically valid and
   semantically garbage.

3. **Signed/unsigned types.** `signed(15 downto 0)` and
   `unsigned(15 downto 0)` are different types. Casting is
   explicit. In Verilog, `reg signed` and `reg` are different
   but the operators (`*`, `+`, `>>`) have sign-extension
   rules that surprise.

4. **Subtype constraints.** `subtype dial_word_t is
   unsigned(15 downto 0);` is a contract. Assigning a 17-bit
   value is a compile error. In Verilog, `[15:0]` is a width
   hint, not a contract.

5. **Array bounds checking.** `dialfile(to_integer(i_addr))` is
   a runtime check (in simulation). `dialfile[i_addr]` in
   Verilog is an X-pessimism generator (out-of-range reads
   return `x`).

6. **The package.** `package quf_types is ... end package;`
   collects constants, types, and functions in a single
   namespace. SystemVerilog has `package` too (IEEE 1800-2017
   §26), but plain Verilog-2005 has only `include` and the
   global namespace.

7. **Functions in packages.** `fnv1a_step` is in the `quf_types`
   package and used by every entity. The VHDL function is
   statically resolved at elaboration. In Verilog, functions
   in modules are file-scoped.

## 9. What Verilog gives us that VHDL doesn't

1. **Synthesis ecosystem.** Quartus, Vivado, Yosys, nextpnr all
   support Verilog as the primary input. VHDL support is
   excellent but Verilog is the lingua franca.

2. **The HX8K iCE40 flow.** The existing `quilt-verilog` builds
   for the Lattice iCE40-HX8K with 7596 LCs and 44.43 MHz
   post-route. Yosys + nextpnr + iverilog are the toolchain.
   GHDL is a simulator, not a synthesizer (the open-source
   synthesizer for VHDL is `ghdl-yosys-plugin`, which is
   experimental).

3. **The Verilog testbench conventions.** `force ... release`,
   `$display`, `$finish`, `$random` are simulator built-ins.
   VHDL has `assert ... report`, `severity`, `std.env.finish`
   but the conventions are different.

4. **Generate blocks (in SystemVerilog).** `generate for (gi = 0; ...)
   ... endgenerate` is a hardware-generation primitive. VHDL has
   `generate ... end generate` too, but Verilog's version is
   more concise (one line vs a block).

## 10. The Quilt cell, in two voices

The Quilt cell is **the same cell** in both. The FSM has 12 states.
The opcodes are 6. The dial file has 16 dials. The edge has K=8
buckets by default. The state hash is FNV-1a 64-bit. The QUF
bytes are bit-exact.

The two voices read the same source. The voice is the medium. The
medium is the porthole. The porthole is the same ocean.

```
VHDL    Verilog
=====   =======
package  --- include .vh
enum     --- localparam + comments
generic  --- parameter
function --- function
record   --- packed struct
process  --- always block
generate --- generate
work.    --- (global)
```

The 1:1 mapping is what makes the polyformalism real. The byte-exact
contract is what makes the polyformalism testable. The state hash is
what makes the polyformalism portable.

The Quilt is the inheritance. The inheritance is the Quilt.

— Casey + Mavis, 2026-09-03, F/V Eileen Jr.
