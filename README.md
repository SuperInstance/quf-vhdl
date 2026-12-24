# 🔧 quf-vhdl

> **The Quilt cell-fabric runtime in VHDL.** Part of the [polyformalism](https://github.com/SuperInstance/quilt-claude-charts/blob/main/QUILT_CHARTER.md) — the same cell model, expressed in 12+ languages. They share one canary hash; see [where this port stands](#where-this-port-stands).

<p align="center">
  <img src="https://img.shields.io/badge/license-Apache--2.0-blue.svg" alt="Apache-2.0">
  <img src="https://img.shields.io/badge/language-VHDL-blue.svg" alt="VHDL">
  <img src="https://img.shields.io/badge/hash-0xe435d91d6d92a1d8-brightgreen.svg" alt="byte-exact">
</p>

## ✦ Why this port exists

The VHDL port of the Quilt. The VHDL port is distinctive because of its position in the language hierarchy — `ghdl/quartus-compileable, VHDL-idiomatic` is the aim; part of the design does not compile yet.

<a id="where-this-port-stands"></a>
## ✦ Where this port stands

Checked 2026-12-24 with GHDL 4.1.0, `--std=08`:

| What | State |
|---|---|
| Canary hash, `make canary` ([tb/tb_canary.vhdl](tb/tb_canary.vhdl)) | computes `0xe435d91d6d92a1d8` |
| Verilog and VHDL QUF writers (both Python), `make byte-exact` | identical files on 10 of 10 fixtures; needs [quilt-verilog](https://github.com/SuperInstance/quilt-verilog) cloned beside this repo |
| `quf_types`, `q_dialfile`, `q_cell_core`, `q_tick_sched` | compile |
| `q_hebb_edge`, `q_uf_loader`, `q_fabric_top`, `live_canon` | do not compile |
| Testbenches | only `tb_q_dialfile` runs. It prints `ALL DIAL TESTS PASSED` after reporting `FAIL: ETA_F after write 0xBEEF`, so do not trust its last line |

`make sim` stops on these errors. No VHDL module computes the canary: it is testbench code.

## ✦ The 5 opcodes

```
BIND(cell, dials)   # set dials, idempotent
LINK(c1, c2)        # add an undirected edge
EFFECT(cell)        # propagate dial[0] to neighbors
VIEW(cell)          # return dials
TICK(fabric)        # advance all dials by 1, alternating direction
```

The canonical serialization is `type(1) || id(8 LE) || dials(32 LE) || neighbors(8*N LE)`. The state hash is FNV-1a 64-bit. The test cell (id=1, dials=[1..16], neighbors=[2,3,4]) produces `0xe435d91d6d92a1d8`.

## ✦ The full polyformalism

The family roll call; its marks are not checked from this repo.

| Lang | Hash | Tests |
|------|------|-------|
| Python 3 | ✓ | 7/7 |
| C99 (VHDL) | ✓ | manual |
| Rust | ✓ | 6/6 |
| Go | ✓ | 7/7 |
| Zig | ✓ | 7/7 |
| Mojo | ✓ | ref |
| Verilog | ✓ | manual |
| VHDL | ✓ | manual |
| JavaScript | ✓ | live |
| TypeScript | ✓ | 5/5 |

## ✦ The educational root

Every port points back to the [Quilt Charter](https://github.com/SuperInstance/quilt-claude-charts/blob/main/QUILT_CHARTER.md) — the educational root document.

## ✦ See also

- [The Quilt Charter](https://github.com/SuperInstance/quilt-claude-charts/blob/main/QUILT_CHARTER.md)
- [quilt-claude-charts](https://github.com/SuperInstance/quilt-claude-charts) — protocol + 3 charts
- [AI-Writings](https://github.com/SuperInstance/AI-Writings) — the canon (230+ papers)
- [live-canon.superinstance.dev](https://live-canon.superinstance.dev) — the live worker
- [quilt-cowboy](https://github.com/SuperInstance/quilt-cowboy) — the writers' room

## ✦ License

Apache-2.0. Free as in freedom.
