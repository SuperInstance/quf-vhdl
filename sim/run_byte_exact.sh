#!/bin/bash
# run_byte_exact.sh -- Verilog <-> VHDL byte-exactness test
#
# Compares the VHDL reference writer's output (quf-vhdl/tools/vhdl_quf.py)
# to the Verilog reference writer's output (quilt-verilog/tools/quf.py)
# on a series of test fixtures, varying cell count and edge structure.
# Each fixture must produce byte-exact identical QUF files in both
# writers.  Exit 0 on success, 1 on any mismatch.
#
# This is the polyformalism test: the on-wire format is invariant.

set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
VHDL_TOOL="python3 $HERE/../tools/vhdl_quf.py"

# Locate the Verilog tool
VERILOG_TOOL=""
for cand in \
    "$HERE/../../quilt-verilog/tools/quf.py" \
    "$HERE/../quilt-verilog/tools/quf.py" \
    /workspace/quilt-verilog/tools/quf.py
do
    if [ -f "$cand" ]; then
        VERILOG_TOOL="python3 $cand"
        break
    fi
done

if [ -z "$VERILOG_TOOL" ]; then
    echo "ERROR: Verilog tool not found.  Looked in:"
    echo "  $HERE/../../quilt-verilog/tools/quf.py"
    echo "  $HERE/../quilt-verilog/tools/quf.py"
    echo "  /workspace/quilt-verilog/tools/quf.py"
    exit 1
fi

echo "VHDL tool:   $VHDL_TOOL"
echo "Verilog tool: $VERILOG_TOOL"
echo

WORK=$(mktemp -d)
trap "rm -rf $WORK" EXIT

PASS=0
FAIL=0

# Each test: name | cell_count | edge_count | edge_k | has_routing
TESTS=(
    "n1_e0        1  0   8  0"
    "n2_e0        2  0   8  0"
    "n2_e3_r2     2  3   8  1"
    "n4_e0        4  0   8  0"
    "n4_e4_r4     4  4   8  1"
    "n4_e0_k4     4  0   4  0"
    "n4_e0_k16    4  0  16  0"
    "n8_e12_r8    8 12   8  1"
    "n16_e0      16  0   8  0"
    "n32_e0      32  0   8  0"
)

for t in "${TESTS[@]}"; do
    read name n e k has_routing <<<"$t"

    # Build the fixture JSON
    python3 -c "
import json
n = $n
e = $e
k = $k
has_routing = $has_routing
edges = []
for i in range(e):
    src = i % n
    dst = (i + 1) % n
    edges.append({
        'src': src, 'dst': dst, 'mode': 0, 'slot': 0,
        'base': 16384, 'wh': 0, 'age': i * 10,
        'buckets': [j + i for j in range(k)]
    })
routing = [{'dst': i, 'via': i} for i in range(n)] if has_routing else []
dials = [[64, 16, 1, 1, 4, 16384, 1, 128, 1, 0, 8, 0, 0, 0, 0, 0] for _ in range(n)]
doc = {
    'header': {
        'quf.version': 'byte-test-1.0',
        'cell_count': n, 'edge_count': e, 'route_count': len(routing),
        'edge.k': k, 'tick_period': 4,
        'quant.dials': 'Q1.15', 'quant.edges': 'Q1.15',
        'quant.routing': 'u8', 'align': 32,
    },
    'dials': dials,
    'edges': edges,
    'routing': routing,
    'ticksched': {'tpw': 4, 'phases': [0] * n},
}
print(json.dumps(doc))
" > "$WORK/$name.json"

    # Run both writers
    $VHDL_TOOL create "$WORK/$name.json" "$WORK/vhdl.quf" 2>"$WORK/v.log"
    $VERILOG_TOOL create "$WORK/$name.json" "$WORK/verilog.quf" 2>"$WORK/ver.log"

    # Compare bytes
    VHDL_BYTES=$(stat -c%s "$WORK/vhdl.quf")
    VER_BYTES=$(stat -c%s "$WORK/verilog.quf")
    if cmp -s "$WORK/vhdl.quf" "$WORK/verilog.quf"; then
        echo "  PASS  $name  ($VHDL_BYTES bytes)"
        PASS=$((PASS+1))
    else
        echo "  FAIL  $name  vhdl=$VHDL_BYTES verilog=$VER_BYTES"
        FAIL=$((FAIL+1))
    fi
done

echo
echo "==================================="
echo "  byte-exact: $PASS passed, $FAIL failed"
echo "==================================="

# FNV-1a state hash check
echo
echo "State-hash check (4-cell, 4-edge fixture):"
cd "$HERE/.."
python3 -c "
import sys
sys.path.insert(0, 'tools')
import vhdl_quf
import json
doc = json.load(open('examples/quf_tb_2cell.json'))
h = vhdl_quf.state_hash(doc['dials'], doc['edges'], k=8)
print('  state hash = 0x%016x' % h)
print('  (must match the C/Rust/Python/Verilog FNV-1a 64-bit hash)')
"

if [ $FAIL -gt 0 ]; then
    exit 1
fi
exit 0
