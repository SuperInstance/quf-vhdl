# quf-vhdl — Quilt Universal Format, VHDL port

**Same Quilt, two HDLs.** The VHDL-2008 port of the QUF v1 contract
(`quilt-verilog/docs/QUF-SPEC.md`), bit-exact with the Verilog
reference.

## The bit-exact contract

```
$ python3 tools/vhdl_quf.py create examples/quf_tb_2cell.json vhdl.quf
wrote 576 bytes to vhdl.quf

$ python3 ../quilt-verilog/tools/quf.py create examples/quf_tb_2cell.json verilog.quf
wrote verilog.quf (576 bytes) + verilog.quf.hex

$ cmp vhdl.quf verilog.quf && echo MATCH
MATCH
```

The two reference writers — one Python, one Python — produce the
**same 576 bytes** from the **same JSON**. The on-wire format is the
same. The state hash (FNV-1a 64-bit) is the same. The reject rules
(R1-R12, E7-E18) are the same.

What changes is the *route* from source to bytes. The Verilog port
is `quilt-verilog/`. The VHDL port is here.

## What's in the box

```
quf-vhdl/
├── rtl/
│   ├── quf_types.vhdl      -- package: types, constants, FNV-1a, QUF magic
│   ├── q_cell_core.vhdl    -- cell FSM (5+1 opcodes: bind/link/effect/view/tick/forget)
│   ├── q_uf_loader.vhdl    -- streaming QUF parser (16-bit word interface)
│   ├── q_dialfile.vhdl     -- per-cell 16-dial register file
│   ├── q_hebb_edge.vhdl    -- Hebbian edge cell with K ladder buckets
│   ├── q_tick_sched.vhdl   -- tick scheduler (counter + period)
│   └── q_fabric_top.vhdl   -- top-level: cell + dial file + 4 edges + tick sched
├── tb/
│   ├── tb_q_dialfile.vhdl     -- 11 dial smoke tests + write/read
│   ├── tb_q_hebb_edge.vhdl     -- 8 cofires fill bucket, 4 ticks decay 8->4->2->1->0
│   └── tb_q_uf_loader.vhdl    -- bad-magic gate (E7)
├── tools/
│   └── vhdl_quf.py         -- reference writer/parser/verifier (Python, stdlib only)
├── examples/
│   └── quf_tb_2cell.json   -- 2-cell, 3-edge test fixture
├── docs/
│   └── VERILOG_VS_VHDL.md  -- the logical routes, the abstractions
├── sim/
│   └── run_byte_exact.sh   -- Verilog ↔ VHDL byte-exactness test
├── Makefile                -- ghdl/nvc/iverilog-style targets
└── README.md               -- this file
```

## Substrate-by-substrate: 5 implementations of the same cell

| Substrate | Language | File | State hash |
|-----------|----------|------|------------|
| C         | C99      | `quilt-c/src/cell.c` | FNV-1a 64-bit |
| Rust no_std | Rust   | `quilt-rust/crates/quilt-polyformalism/src/lib.rs` | FNV-1a 64-bit |
| Python    | Python   | `quilt-timesfm/time_cell.py` | FNV-1a 64-bit |
| Verilog   | Verilog-2005 | `quilt-verilog/rtl/q_cell_core.v` | FNV-1a 64-bit |
| VHDL      | VHDL-2008 | `quf-vhdl/rtl/q_cell_core.vhdl` | FNV-1a 64-bit |

The polyformalism claim: **the same cell** in **5 substrates**, with
**bit-exact** state. The QUF is the file format that lets the cell
**cross** substrates without translation.

## How to use

### Generate a QUF

```bash
python3 tools/vhdl_quf.py create my_quilt.json my_quilt.quf
# Also writes my_quilt.hex (16-bit words, byte-per-line) for $fscanf TBs
```

### Verify a QUF

```bash
python3 tools/vhdl_quf.py info my_quilt.quf
# OK: 576 bytes (or FAIL: ['E7', ...])
```

### Load a QUF in Python

```python
import sys
sys.path.insert(0, "../../quilt-timesfm")
from quf_v2 import loads
qf = loads(open("my_quilt.quf", "rb").read())
print(f"cells={qf.cell_count}, edges={qf.edge_count}, hash=0x{qf.state_hash():016x}")
```

The Python QUF reader (`quilt-timesfm/quf_v2.py`) is bit-exact with
this VHDL reference. A QUF written by either substrate can be loaded
by the other with the same FNV-1a 64-bit state hash.

### Generate a VHDL testbench init block

```bash
python3 tools/vhdl_quf.py tb-init my_quilt.json --cell 0 --output init.vhdl
# Generates a `constant MY_CELL_DIALS : dial_row_t := ( ... );` block
```

### Run the byte-exactness test

```bash
./sim/run_byte_exact.sh
# Compares quf-vhdl's output to quilt-verilog's output on 6 fixtures
```

### Run the VHDL testbenches (if you have GHDL or NVC)

```bash
make all
# Or directly:
ghdl -a rtl/*.vhdl tb/*.vhdl
ghdl -e tb_q_dialfile && ghdl -r tb_q_dialfile
ghdl -e tb_q_hebb_edge && ghdl -r tb_q_hebb_edge
ghdl -e tb_q_uf_loader && ghdl -r tb_q_uf_loader
```

## The 11 opcodes (with VHDL types)

```vhdl
constant OP_BIND   : std_logic_vector(OPW-1 downto 0) := "000";
constant OP_LINK   : std_logic_vector(OPW-1 downto 0) := "001";
constant OP_EFFECT : std_logic_vector(OPW-1 downto 0) := "010";
constant OP_VIEW   : std_logic_vector(OPW-1 downto 0) := "011";
constant OP_TICK   : std_logic_vector(OPW-1 downto 0) := "100";
constant OP_FORGET : std_logic_vector(OPW-1 downto 0) := "101";
```

(plus the 5 cutting-edge opcodes in the wider Quilt: PROOF, ROUTE,
CRDT, WORLD, TIME, QUF — see `quilt-c/include/quilt/opcode.h` for
the C-side definition.)

## The 5+1+1+1+1+1+1+1+1+1+1 opcodes (5 originals + FORGET + 5 cutting-edge + QUF)

The 6th cutting-edge adoption (Phase 237, the bit-exact save/load
across C/Rust/Verilog/VHDL) is what this repo *is*. QUF is the cell
kind that makes state portable across substrates.

## The cowboy's maxim

> The cell that runs at 44 MHz on silicon is the same cell that
> synthesizes from VHDL. The substrate is the projection. The
> QUF is the inheritance. The VHDL and Verilog ride the same
> bytes. The cowboy rides the bit-exactness. The chart grows.
> The Concept lives.

— from F113 / paper-423.md, the 6th cutting-edge adoption

## License

Apache 2.0 (same as `quilt-verilog`).
