# =============================================================================
# Mahoraga v0 Makefile
# Targets: make test, make test-generics, make sim, make lint, make clean
# =============================================================================
GHDL      ?= ghdl
GHDL_STD  ?= --std=08 -frelaxed
BUILD_DIR := build
RTL_FILES := $(shell grep -v '^\#' rtl/file_list.txt)
TB_FILE   := sim/tb/tb_mahoraga.vhd
TEST_ASM  ?= sw/tests/test_smoke.s
IMEM_HEX  := $(BUILD_DIR)/test_smoke.hex
RTL_TRACE := $(BUILD_DIR)/rtl_trace.txt
GLD_TRACE := $(BUILD_DIR)/golden_trace.txt
WAVE_GHW  := $(BUILD_DIR)/tb_mahoraga.ghw

TESTS     := test_smoke test_hardening

.PHONY: all test test-generics compiler-gen compiler-check compiler-smoke compiler-bench bench-host arena-sim arena-synth sim lint clean

all: test

$(BUILD_DIR):
	mkdir -p $(BUILD_DIR)

$(IMEM_HEX): $(TEST_ASM) tools/asm/mahoraga_asm.py | $(BUILD_DIR)
	python3 tools/asm/mahoraga_asm.py $(TEST_ASM) -o $(IMEM_HEX)

lint: | $(BUILD_DIR)
	@for f in $(RTL_FILES) $(TB_FILE); do \
		echo "[lint] $$f"; \
		$(GHDL) -a $(GHDL_STD) --workdir=$(BUILD_DIR) $$f || exit 1; \
	done
	$(GHDL) -e $(GHDL_STD) --workdir=$(BUILD_DIR) tb_mahoraga

sim: $(IMEM_HEX) lint
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) tb_mahoraga \
		-gG_IMEM_FILE=$(IMEM_HEX) -gG_TRACE_FILE=$(RTL_TRACE) \
		--wave=$(WAVE_GHW)

test: lint
	@for t in $(TESTS); do \
		echo "=== Running lockstep test: $$t ==="; \
		python3 tools/asm/mahoraga_asm.py sw/tests/$$t.s -o $(BUILD_DIR)/$$t.hex || exit 1; \
		$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) tb_mahoraga \
			-gG_IMEM_FILE=$(BUILD_DIR)/$$t.hex -gG_TRACE_FILE=$(BUILD_DIR)/$${t}_rtl.txt \
			--wave=$(BUILD_DIR)/$$t.ghw || exit 1; \
		python3 sim/golden/mahoraga_sim.py $(BUILD_DIR)/$$t.hex -t $(BUILD_DIR)/$${t}_golden.txt || exit 1; \
		python3 tools/trace_diff.py $(BUILD_DIR)/$${t}_rtl.txt $(BUILD_DIR)/$${t}_golden.txt || exit 1; \
	done

test-generics: lint
	@echo "=== [1/6] Default generics (XLEN=32, DIV=true, IND=true, NIBBLE=false) ==="
	$(GHDL) -e $(GHDL_STD) --workdir=$(BUILD_DIR) mahoraga_top_min
	@echo "=== [2/6] G_FU_DIV_EN=false ==="
	$(GHDL) -e $(GHDL_STD) --workdir=$(BUILD_DIR) -gG_FU_DIV_EN=false mahoraga_top_min
	@echo "=== [3/6] G_RF_INDIRECT_EN=false ==="
	$(GHDL) -e $(GHDL_STD) --workdir=$(BUILD_DIR) -gG_RF_INDIRECT_EN=false mahoraga_top_min
	@echo "=== [4/6] G_SWAR_NIBBLE_EN=true ==="
	$(GHDL) -e $(GHDL_STD) --workdir=$(BUILD_DIR) -gG_SWAR_NIBBLE_EN=true mahoraga_top_min
	@echo "=== [5/6] INT_IMEM_EN=false, INT_DMEM_EN=false ==="
	$(GHDL) -e $(GHDL_STD) --workdir=$(BUILD_DIR) -gINT_IMEM_EN=false -gINT_DMEM_EN=false mahoraga_top_min
	@echo "=== [6/6] XLEN=64 ==="
	mkdir -p $(BUILD_DIR)/gen64
	sed 's/constant XLEN[[:space:]]*:[[:space:]]*natural[[:space:]]*:=[[:space:]]*32;/constant XLEN : natural := 64;/' rtl/core/mahoraga_pkg.vhd > $(BUILD_DIR)/gen64/mahoraga_pkg.vhd
	$(GHDL) -a $(GHDL_STD) --workdir=$(BUILD_DIR)/gen64 $(BUILD_DIR)/gen64/mahoraga_pkg.vhd
	@for f in $(filter-out rtl/core/mahoraga_pkg.vhd,$(RTL_FILES)); do \
		$(GHDL) -a $(GHDL_STD) --workdir=$(BUILD_DIR)/gen64 $$f || exit 1; \
	done
	$(GHDL) -e $(GHDL_STD) --workdir=$(BUILD_DIR)/gen64 mahoraga_top_min
	@echo "=== ALL 6 GENERIC CONFIGURATIONS COMPILED & ELABORATED CLEANLY ==="

compiler-gen:
	python3 sw/compiler/idf_compiler_maker.py --gen-only

compiler-check: compiler-gen
	python3 -c "import xml.etree.ElementTree as ET; [ET.parse(p) for p in ('build/compiler/mahoraga.opp','build/compiler/mahoraga.adf','build/compiler/mahoraga.idf')]; print('[compiler-check] XML well-formedness OK')"
	python3 sw/compiler/idf_compiler_maker.py --compile sw/benchmarks/bench_suite.c -o build/compiler/bench_suite.tpef -O3

compiler-smoke: compiler-gen
	python3 sw/compiler/idf_compiler_maker.py --compile sw/compiler/examples/smoke_c.c -o build/compiler/smoke_c -O3
	python3 sw/compiler/idf_compiler_maker.py --compile sw/compiler/examples/intrinsics_c.c -o build/compiler/intrinsics_c -O3 --intrinsics

compiler-bench: compiler-gen
	python3 sw/compiler/idf_compiler_maker.py --compile sw/benchmarks/bench_suite.c -o build/compiler/bench_plain -O3
	python3 sw/compiler/idf_compiler_maker.py --compile sw/benchmarks/bench_suite.c -o build/compiler/bench_intrinsics -O3 --intrinsics

bench-host: | $(BUILD_DIR)
	gcc -std=c99 -O2 -Wall -Wextra -D__HOST_BENCH__ sw/benchmarks/bench_suite.c -o $(BUILD_DIR)/bench_host
	./$(BUILD_DIR)/bench_host || true

arena-sim:
	python3 sw/benchmarks/arena/run_arena_sim.py

arena-synth:
	python3 sw/benchmarks/arena/run_arena_synth.py

clean:
	rm -rf $(BUILD_DIR) *.ghw *.vcd work-obj08.cf __pycache__
	find . -type d -name '__pycache__' -exec rm -rf {} +
