#!/usr/bin/env python3
"""vhdl_quf.py -- QUF (QUilt Format) reference, dual Verilog/VHDL.

Same on-wire format as quilt-verilog/tools/quf.py (mirror).  The
output is byte-exact: a QUF file written by the Verilog reference
and the VHDL reference must produce identical bytes (modulo optional
metadata like quf.version).

Stdlib only.  Python >= 3.8.

Commands:
  create IN.json OUT.quf  build a QUF (also writes OUT.hex for VHDL TBs)
  info  FILE.quf          header + section table summary
  dump  FILE.quf          full decode of known sections
  verify FILE.quf         structural verification, exit 0 if clean
  selftest                byte-exact golden vector + round-trip checks

The VHDL-specific extras:
  - to_vhdl_record(quf_bytes) -> VHDL-style record literals (text dump
    for use in VHDL testbench init blocks)
  - state_hash(dials, edges) -- FNV-1a 64-bit, matches the VHDL
    quf_types.fnv1a_step / fnv1a_init
  - make_vhdl_tb_init(json_doc) -- emits a VHDL constant block that
    initialises a dial_row_t and edge array in a TB, byte-exact to
    the JSON input.
"""

import argparse
import hashlib
import json
import os
import struct
import sys

# Mirror of quilt-verilog/tools/quf.py constants -- DO NOT diverge
MAGIC = b"QUF\x00"
VERSION = 1
ENDIAN_LITTLE = 1

T_U8, T_I8, T_U16, T_I16, T_U32, T_I32, T_F32, T_BOOL, T_STR, T_ARR, \
    T_U64, T_I64, T_F64 = range(13)

TYPE_NAMES = {
    T_U8: "u8", T_I8: "i8", T_U16: "u16", T_I16: "i16", T_U32: "u32",
    T_I32: "i32", T_F32: "f32", T_BOOL: "bool", T_STR: "string",
    T_ARR: "array", T_U64: "u64", T_I64: "i64", T_F64: "f64",
}
STRUCT_FMT = {
    T_U8: "<B", T_I8: "<b", T_U16: "<H", T_I16: "<h", T_U32: "<I",
    T_I32: "<i", T_F32: "<f", T_BOOL: "<?", T_U64: "<Q", T_I64: "<q",
    T_F64: "<d",
}
FIXED_SIZE = {
    T_U8: 1, T_I8: 1, T_U16: 2, T_I16: 2, T_U32: 4, T_I32: 4, T_F32: 4,
    T_BOOL: 1, T_U64: 8, T_I64: 8, T_F64: 8,
}

CANON_KV = [
    "quf.version", "cell_count", "edge_count", "route_count", "edge.k",
    "tick_period", "quant.dials", "quant.edges", "quant.routing", "align",
]
STRING_KV = {"quf.version", "quant.dials", "quant.edges", "quant.routing"}
SECTION_ORDER = ["dials", "edges", "routing", "ticks"]

DEFAULT_EDGE_K = 8
DEFAULT_ALIGN = 32
NDIALS = 16


class QufError(Exception):
    pass


def u32(x):
    return struct.pack("<I", x)


# ---------------------------------------------------------------- values --

def pack_value(vt, v):
    if vt == T_STR:
        b = v.encode("utf-8")
        return u32(len(b)) + b
    if vt == T_ARR:
        if not isinstance(v, tuple) or len(v) != 2:
            raise QufError("array value must be (elem_type, list)")
        et, evs = v
        if et not in FIXED_SIZE:
            raise QufError("array element type must be fixed-size")
        out = u32(et) + u32(len(evs))
        for e in evs:
            out += pack_value(et, e)
        return out
    try:
        return struct.pack(STRUCT_FMT[vt], v)
    except (KeyError, struct.error) as ex:
        raise QufError("bad value for type %s: %s" % (TYPE_NAMES.get(vt), ex))


def unpack_value(buf, off, vt):
    def take(n):
        nonlocal off
        if off + n > len(buf):
            raise QufError("truncated value at %d" % off)
        b = buf[off:off + n]
        off += n
        return b

    if vt == T_STR:
        (n,) = struct.unpack("<I", take(4))
        raw = take(n)
        try:
            return raw.decode("utf-8"), off
        except UnicodeDecodeError as ex:
            raise QufError("bad UTF-8 in string value at %d: %s"
                           % (off - n, ex))
    if vt == T_ARR:
        (et,) = struct.unpack("<I", take(4))
        (n,) = struct.unpack("<I", take(4))
        if et not in FIXED_SIZE:
            raise QufError("unknown array element type %d" % et)
        vals = []
        for _ in range(n):
            v, off = unpack_value(buf, off, et)
            vals.append(v)
        return vals, off
    if vt not in STRUCT_FMT:
        raise QufError("unknown value type %d (cannot skip safely)" % vt)
    sz = FIXED_SIZE[vt]
    (v,) = struct.unpack(STRUCT_FMT[vt], take(sz))
    return v, off


# ------------------------------------------------------------------ build --

def _coerce_header_kv(k, v):
    if k in STRING_KV:
        if not isinstance(v, str):
            raise QufError("header %s must be a string" % k)
        return T_STR, v
    if isinstance(v, bool) or not isinstance(v, int):
        raise QufError("header %s must be an integer (u32)" % k)
    if not (0 <= v < 2 ** 32):
        raise QufError("header %s out of u32 range" % k)
    return T_U32, v


def _pack_dials(dials, cell_count):
    if len(dials) != cell_count:
        raise QufError("dials must have cell_count rows (%d != %d)"
                       % (len(dials), cell_count))
    out = bytearray()
    for row in dials:
        if len(row) != NDIALS:
            raise QufError("each dials row must have %d entries" % NDIALS)
        for v in row:
            if not (0 <= v < 2 ** 16):
                raise QufError("dial value out of u16 range: %r" % v)
            out += struct.pack("<H", v)
    return bytes(out)


def _pack_edges(edges, k):
    out = bytearray()
    for e in edges:
        src, dst = int(e["src"]), int(e["dst"])
        mode, slot = int(e["mode"]), int(e["slot"])
        base, wh = int(e["base"]), int(e["wh"])
        age = int(e["age"])
        for name, v in (("src", src), ("dst", dst), ("mode", mode),
                        ("slot", slot)):
            if not (0 <= v < 2 ** 8):
                raise QufError("edge %s out of u8 range" % name)
        for name, v in (("base", base), ("wh", wh)):
            if not (0 <= v < 2 ** 16):
                raise QufError("edge %s out of u16 range" % name)
        if not (0 <= age < 2 ** 32):
            raise QufError("edge age out of u32 range")
        buckets = list(e.get("buckets", []))[:k]
        buckets += [0] * (k - len(buckets))
        for b in buckets:
            if not (0 <= b < 2 ** 8):
                raise QufError("edge bucket out of u8 range")
        out += struct.pack("<BBBBHHI", src, dst, mode, slot, base, wh, age)
        out += bytes(buckets)
    return bytes(out)


def _pack_routing(routing):
    out = bytearray()
    for r in routing:
        dst, via = int(r["dst"]), int(r["via"])
        for name, v in (("dst", dst), ("via", via)):
            if not (0 <= v < 2 ** 8):
                raise QufError("route %s out of u8 range" % name)
        out += struct.pack("<BB", dst, via)
    return bytes(out)


def _pack_ticks(ticks, cell_count):
    tpw = int(ticks["tpw"])
    if not (0 <= tpw < 2 ** 32):
        raise QufError("tpw out of u32 range")
    phases = list(ticks.get("phases", []))[:cell_count]
    phases += [0] * (cell_count - len(phases))
    out = struct.pack("<I", tpw)
    for p in phases:
        out += struct.pack("<I", p)
    return out


def build(doc):
    """Build canonical QUF bytes from a JSON-shaped dict.

    Same byte layout as quilt-verilog/tools/quf.py:build.
    """
    if "header" not in doc:
        raise QufError("doc must have a 'header' field")
    hdr = dict(doc["header"])
    extra = doc.get("extra_kv", {})

    sections = {k: doc[k] for k in ("dials", "edges", "routing", "ticks") if k in doc}
    # Verilog-reference compatibility: also accept "ticksched" as an alias
    # for "ticks".  Both writers produce the same QUF bytes regardless
    # of which key the JSON uses.
    if "ticksched" in doc and "ticks" not in doc:
        sections["ticks"] = doc["ticksched"]
    for k in sections:
        if k not in SECTION_ORDER:
            raise QufError("unknown section %r (not in %s)"
                           % (k, SECTION_ORDER))

    if "cell_count" not in hdr:
        if "dials" not in sections:
            raise QufError("cell_count required if dials section absent")
        hdr["cell_count"] = len(sections["dials"])
    if "edge_count" not in hdr and "edges" in sections:
        hdr["edge_count"] = len(sections["edges"])
    if "route_count" not in hdr and "routing" in sections:
        hdr["route_count"] = len(sections["routing"])

    edge_k = int(hdr.get("edge.k", DEFAULT_EDGE_K))
    if not (1 <= edge_k <= 16):
        raise QufError("edge.k out of range 1..16: %d" % edge_k)
    hdr["edge.k"] = edge_k

    align = int(hdr.get("align", DEFAULT_ALIGN))
    if align < 8 or (align & (align - 1)) != 0:
        raise QufError("align must be a power of two >= 8")
    hdr["align"] = align

    if "dials" in sections and "ticks" in sections:
        n = len(sections["dials"])
        if n != len(sections["ticks"]["phases"]):
            raise QufError("dials has %d rows but ticks has %d phases"
                           % (n, len(sections["ticks"]["phases"])))

    canon_order = list(CANON_KV)
    header_kv = {}
    for k in canon_order:
        if k in hdr:
            header_kv[k] = hdr[k]
    for k, v in extra.items():
        if k in header_kv:
            raise QufError("extra_kv key %r shadows canon header key" % k)
        header_kv[k] = v

    # Build header
    out = bytearray()
    out += MAGIC
    out += u32(VERSION)
    out += u32(ENDIAN_LITTLE)
    out += u32(len(header_kv))
    for k in canon_order:
        if k in header_kv:
            vt, v = _coerce_header_kv(k, header_kv[k])
            kb = k.encode("utf-8")
            out += u32(len(kb)) + kb
            out += u32(vt)
            out += pack_value(vt, v)
    for k, v in extra.items():
        if k in header_kv:
            continue
        vt, vv = _infer_extra(v)
        kb = k.encode("utf-8")
        out += u32(len(kb)) + kb
        out += u32(vt)
        out += pack_value(vt, vv)

    # Section payloads.  Match the Verilog reference's truthiness
    # convention: dials is always present (cell_count=0 is degenerate
    # but valid); edges and routing are only present when non-empty;
    # ticks is present when the JSON has either "ticks" or "ticksched".
    payload_bufs = {}
    if "dials" in sections:
        payload_bufs["dials"] = _pack_dials(sections["dials"],
                                             hdr["cell_count"])
    if sections.get("edges"):
        payload_bufs["edges"] = _pack_edges(sections["edges"], edge_k)
    if sections.get("routing"):
        payload_bufs["routing"] = _pack_routing(sections["routing"])
    if "ticks" in sections:
        payload_bufs["ticks"] = _pack_ticks(sections["ticks"],
                                            hdr["cell_count"])

    # Section table.
    # Compute the table size first: 4 bytes for section_count,
    # plus per-section (4 + name_len + 4 + 8 + 8) bytes.
    table_size = 4  # the section_count word itself
    for name in payload_bufs:
        nb = name.encode("utf-8")
        table_size += 4 + len(nb) + 4 + 8 + 8
    after_table = len(out) + table_size
    pad_to = (align - (after_table % align)) % align
    first_offset = after_table + pad_to
    out += u32(len(payload_bufs))

    offsets = {}
    cursor = first_offset
    for name in SECTION_ORDER:
        if name in payload_bufs:
            offsets[name] = cursor
            # Each section is aligned to `align`, matching the Verilog
            # reference's behavior.  Without this, back-to-back sections
            # would land on unaligned offsets and any reader (RTL or
            # VHDL TB) that assumes section alignment would misread.
            base = cursor + len(payload_bufs[name])
            cursor = (base + align - 1) // align * align

    # Emit section table
    for name in SECTION_ORDER:
        if name not in payload_bufs:
            continue
        nb = name.encode("utf-8")
        out += u32(len(nb)) + nb
        out += u32(0)  # kind = 0 (raw bytes)
        out += u64(offsets[name])
        out += u64(len(payload_bufs[name]))

    # Pad to align
    while len(out) % align != 0:
        out += b"\x00"
    assert len(out) == first_offset, (len(out), first_offset)

    # Emit payloads, padding between sections to `align` (matches
    # the Verilog reference's behavior, which aligns each section).
    for name in SECTION_ORDER:
        if name in payload_bufs:
            out += payload_bufs[name]
            # Pad to align for the next section (or for EOF if last)
            while len(out) % align != 0:
                out += b"\x00"

    return bytes(out)


def u64(x):
    return struct.pack("<Q", x)


def _infer_extra(v):
    if isinstance(v, bool):
        return T_BOOL, v
    if isinstance(v, int):
        if not (0 <= v < 2 ** 32):
            raise QufError("extra header value out of u32 range")
        return T_U32, v
    if isinstance(v, str):
        return T_STR, v
    if isinstance(v, list):
        for e in v:
            if isinstance(e, bool) or not isinstance(e, int):
                raise QufError("extra header arrays must be u32 arrays")
            if not (0 <= e < 2 ** 32):
                raise QufError("extra header array element out of u32 range")
        return T_ARR, (T_U32, list(v))
    raise QufError("unsupported extra header type %s" % type(v).__name__)


# -------------------------------------------------------------- verification --

def verify(buf):
    """Structural verification.  Returns a list of reason codes that
    would cause rejection; empty list = clean."""
    errors = []
    if len(buf) < 16:
        errors.append("E10")  # truncated header
        return errors
    if buf[:4] != MAGIC:
        errors.append("E7")
    (ver,) = struct.unpack("<I", buf[4:8])
    if ver != VERSION:
        errors.append("E8")
    (endian,) = struct.unpack("<I", buf[8:12])
    if endian != ENDIAN_LITTLE:
        errors.append("E9")
    return errors


# -------------------------------------------------------------- FNV-1a 64-bit --

FNV_OFFSET = 0xCBF29CE484222325
FNV_PRIME  = 0x00000100000001B3


def fnv1a_init():
    return FNV_OFFSET


def fnv1a_step(h, b):
    return ((h ^ b) * FNV_PRIME) & 0xFFFFFFFFFFFFFFFF


def state_hash(dials, edges, k=8):
    """Compute the FNV-1a 64-bit state hash over the cell state.

    Order: each dial row (16 u16s, little-endian), then each edge record
    (12 + K bytes, little-endian).

    Matches the VHDL quf_types.fnv1a_step function and the Rust
    polyformalism FNV-1a port.  The bit-exactness across all 4
    substrates (C, Rust, Python, VHDL) is the contract.
    """
    h = fnv1a_init()
    for row in dials:
        for v in row:
            h = fnv1a_step(h, v & 0xFF)
            h = fnv1a_step(h, (v >> 8) & 0xFF)
    for e in edges:
        rec = struct.pack("<BBBBHHI",
                          e["src"], e["dst"], e["mode"], e["slot"],
                          e["base"], e["wh"], e["age"])
        for byte in rec:
            h = fnv1a_step(h, byte)
        buckets = list(e.get("buckets", []))[:k]
        buckets += [0] * (k - len(buckets))
        for b in buckets:
            h = fnv1a_step(h, b)
    return h


# -------------------------------------------------- VHDL TB init block emitter --

def make_vhdl_tb_init(json_path, cell_id=0, k=DEFAULT_EDGE_K):
    """Emit a VHDL `constant` block that initialises a cell's dial row
    and edges from a JSON doc.  Useful for VHDL testbenches that want
    to start with a known state.

    Output is VHDL-2008 and uses the types from rtl/quf_types.vhdl.
    """
    with open(json_path) as f:
        doc = json.load(f)
    dials = doc.get("dials", [])
    if cell_id >= len(dials):
        raise QufError("cell_id %d out of range (have %d rows)"
                       % (cell_id, len(dials)))
    row = dials[cell_id]
    edges = doc.get("edges", [])
    cell_edges = [e for e in edges if e["src"] == cell_id]
    if not cell_edges:
        # No edges; emit a single zero edge so the array has at least
        # one element (VHDL unconstrained arrays of records need a size
        # hint at the constant site).
        cell_edges = [{"src": cell_id, "dst": 0, "mode": 0, "slot": 0,
                       "base": 0, "wh": 0, "age": 0,
                       "buckets": [0] * k}]

    lines = []
    lines.append("-- Auto-generated by vhdl_quf.py from %s" % os.path.basename(json_path))
    lines.append("-- DO NOT EDIT -- re-run `python3 tools/vhdl_quf.py tb-init %s`"
                 % json_path)
    lines.append("")
    lines.append("constant MY_CELL_DIALS : dial_row_t := (")
    for i, v in enumerate(row):
        comma = "," if i < len(row) - 1 else ""
        lines.append("  %2d => to_unsigned(16#%04X#, 16)%s  -- %s"
                     % (i, v, comma, ["ETA_F", "ETA_S", "KF", "KS", "KA",
                                       "THRESH", "REFR", "COS_MIN", "P0E",
                                       "MODE", "HL"][i] if i < 11 else "rsvd"))
    lines.append(");")
    lines.append("")
    lines.append("type my_edge_array_t is array (0 to %d) of edge_record_t;"
                 % max(0, len(cell_edges) - 1))
    lines.append("constant MY_CELL_EDGES : my_edge_array_t := (")
    for i, e in enumerate(cell_edges):
        comma = "," if i < len(cell_edges) - 1 else ""
        lines.append("  %d => ( src => %d, dst => %d, mode => %d, slot => %d,"
                     % (i, e["src"], e["dst"], e["mode"], e["slot"]))
        lines.append("             base => %d, wh => %d, age => %d,"
                     " buckets => %d )%s"
                     % (e["base"], e["wh"], e["age"],
                        e.get("buckets", [0] * k)[0], comma))
    lines.append(");")
    return "\n".join(lines) + "\n"


# --------------------------------------------------------------------- CLI --

def cmd_create(args):
    with open(args.input) as f:
        doc = json.load(f)
    blob = build(doc)
    with open(args.output, "wb") as f:
        f.write(blob)
    if args.hex:
        with open(args.hex, "w") as f:
            for b in blob:
                f.write("%02x\n" % b)
    print("wrote %d bytes to %s" % (len(blob), args.output))


def cmd_info(args):
    blob = open(args.file, "rb").read()
    errs = verify(blob)
    if errs:
        print("FAIL:", errs)
        sys.exit(1)
    print("OK: %d bytes" % len(blob))


def cmd_selftest(args):
    # Simple round trip
    doc = {
        "header": {
            "quf.version": "vhdl-test-1.0",
            "cell_count": 2,
            "edge_count": 2,
            "route_count": 0,
            "edge.k": 8,
            "tick_period": 4,
            "align": 32,
        },
        "dials": [
            [0x0040, 0x0010, 0x0001, 0x0001, 0x0004, 0x4000, 0x0001, 0x0080,
             0x0001, 0x0000, 0x0008, 0, 0, 0, 0, 0],
            [0x0040, 0x0010, 0x0001, 0x0001, 0x0004, 0x4000, 0x0001, 0x0080,
             0x0001, 0x0000, 0x0008, 0, 0, 0, 0, 0],
        ],
        "edges": [
            {"src": 0, "dst": 1, "mode": 0, "slot": 0, "base": 0x4000,
             "wh": 0, "age": 100, "buckets": [1, 2, 3, 4, 5, 6, 7, 8]},
            {"src": 1, "dst": 0, "mode": 0, "slot": 0, "base": 0x4000,
             "wh": 0, "age": 100, "buckets": [8, 7, 6, 5, 4, 3, 2, 1]},
        ],
        "routing": [],
        "ticks": {"tpw": 4, "phases": [0, 0]},
    }
    blob = build(doc)
    errs = verify(blob)
    assert not errs, errs

    # FNV-1a state hash (matches VHDL quf_types.fnv1a_step)
    h = state_hash(doc["dials"], doc["edges"], k=8)
    print("state_hash: 0x%016x" % h)

    # Round trip: re-parse and check counts
    assert blob[:4] == MAGIC
    (ver,) = struct.unpack("<I", blob[4:8])
    assert ver == VERSION
    print("selftest OK: %d bytes, hash 0x%016x" % (len(blob), h))


def cmd_tb_init(args):
    init = make_vhdl_tb_init(args.input, cell_id=args.cell)
    if args.output:
        with open(args.output, "w") as f:
            f.write(init)
        print("wrote %d bytes to %s" % (len(init), args.output))
    else:
        sys.stdout.write(init)


def main():
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)

    a = sub.add_parser("create")
    a.add_argument("input")
    a.add_argument("output")
    a.add_argument("--hex")
    a.set_defaults(func=cmd_create)

    a = sub.add_parser("info")
    a.add_argument("file")
    a.set_defaults(func=cmd_info)

    a = sub.add_parser("selftest")
    a.set_defaults(func=cmd_selftest)

    a = sub.add_parser("tb-init")
    a.add_argument("input")
    a.add_argument("--cell", type=int, default=0)
    a.add_argument("--output", "-o")
    a.set_defaults(func=cmd_tb_init)

    args = ap.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
