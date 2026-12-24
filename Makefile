# Makefile for quf-vhdl
#
# Targets:
#   make selftest    -- run the Python reference self-test
#   make byte-exact  -- run the Verilog <-> VHDL byte-exactness test
#   make canary      -- compute the canary hash in GHDL
#   make all         -- run all checks
#   make clean       -- remove generated artifacts
#
# VHDL simulation targets (require GHDL or NVC):
#   make ghdl        -- analyze + elaborate + run all TBs with GHDL
#   make nvc         -- same with NVC
#   make sim         -- prefer ghdl, fall back to nvc

QUILT_VERILOG ?= ../quilt-verilog
VHDL_FILES    := $(wildcard rtl/*.vhdl) $(wildcard tb/*.vhdl)

.PHONY: all selftest byte-exact canary clean ghdl nvc sim

all: selftest byte-exact

selftest:
	@python3 tools/vhdl_quf.py selftest

byte-exact:
	@./sim/run_byte_exact.sh

canary:
	@ghdl -a --std=08 rtl/quf_types.vhdl tb/tb_canary.vhdl
	@ghdl -e --std=08 tb_canary
	@ghdl -r --std=08 tb_canary

# VHDL simulation -- prefer GHDL, fall back to NVC
ghdl:
	@if command -v ghdl >/dev/null 2>&1; then \
		echo ">>> Analyzing with GHDL"; \
		ghdl -a --std=08 rtl/quf_types.vhdl rtl/q_dialfile.vhdl rtl/q_hebb_edge.vhdl rtl/q_cell_core.vhdl rtl/q_tick_sched.vhdl rtl/q_uf_loader.vhdl rtl/q_fabric_top.vhdl; \
		ghdl -a --std=08 tb/tb_q_dialfile.vhdl tb/tb_q_hebb_edge.vhdl tb/tb_q_uf_loader.vhdl; \
		echo ">>> Elaborating + running tb_q_dialfile"; \
		ghdl -e --std=08 tb_q_dialfile && ghdl -r --std=08 tb_q_dialfile; \
		echo ">>> Elaborating + running tb_q_hebb_edge"; \
		ghdl -e --std=08 tb_q_hebb_edge && ghdl -r --std=08 tb_q_hebb_edge; \
		echo ">>> Elaborating + running tb_q_uf_loader"; \
		ghdl -e --std=08 tb_q_uf_loader && ghdl -r --std=08 tb_q_uf_loader; \
	else \
		echo "GHDL not found -- skipping VHDL sim"; \
		exit 0; \
	fi

nvc:
	@if command -v nvc >/dev/null 2>&1; then \
		echo ">>> Analyzing with NVC"; \
		nvc -a --std=2008 rtl/quf_types.vhdl rtl/q_dialfile.vhdl rtl/q_hebb_edge.vhdl rtl/q_cell_core.vhdl rtl/q_tick_sched.vhdl rtl/q_uf_loader.vhdl rtl/q_fabric_top.vhdl tb/*.vhdl; \
		echo ">>> Elaborating + running all TBs"; \
		for tb in tb_q_dialfile tb_q_hebb_edge tb_q_uf_loader; do \
			echo "  >>> $$tb"; \
			nvc -e --std=2008 $$tb -r $$tb; \
		done; \
	else \
		echo "NVC not found -- skipping VHDL sim"; \
		exit 0; \
	fi

sim: ghdl

clean:
	@find . -name "*.cf" -delete 2>/dev/null || true
	@find . -name "*.o" -delete 2>/dev/null || true
	@rm -f tb_canary *.quf *.hex 2>/dev/null || true
	@echo "cleaned"
