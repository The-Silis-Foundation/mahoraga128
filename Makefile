# =============================================================================
# Mahoraga v0 Makefile
# Targets: make test, make test-generics, make test-stalls, make test-realtime,
#          make eval-sim, make eval-synth, make sim, make lint, make clean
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

.PHONY: all test test-generics test-stalls test-realtime test-verif test-priv test-mmu test-arch-cfg test-b64 test-sv39 test-cache test-atomic-plic test-bp test-smt test-linux-soc test-linux-sv32 fast-sim fast64-sim test-fast64 compiler-gen compiler-check compiler-smoke compiler-bench bench-host eval-sim eval-synth sim lint clean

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
	$(GHDL) -e $(GHDL_STD) --workdir=$(BUILD_DIR) mahoraga_top_min
	@echo "=== [1/9] Default generics (XLEN=32, DIV=true, IND=true, NIBBLE=false) ==="
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) mahoraga_top_min --stop-time=1ns
	@echo "=== [2/9] G_FU_DIV_EN=false ==="
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) mahoraga_top_min -gG_FU_DIV_EN=false --stop-time=1ns
	@echo "=== [3/9] G_RF_INDIRECT_EN=false ==="
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) mahoraga_top_min -gG_RF_INDIRECT_EN=false --stop-time=1ns
	@echo "=== [4/9] G_SWAR_NIBBLE_EN=true ==="
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) mahoraga_top_min -gG_SWAR_NIBBLE_EN=true --stop-time=1ns
	@echo "=== [5/9] INT_IMEM_EN=false, INT_DMEM_EN=false ==="
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) mahoraga_top_min -gINT_IMEM_EN=false -gINT_DMEM_EN=false --stop-time=1ns
	@echo "=== [6/9] XLEN=64 ==="
	mkdir -p $(BUILD_DIR)/gen64
	sed 's/constant XLEN[[:space:]]*:[[:space:]]*natural[[:space:]]*:=[[:space:]]*32;/constant XLEN : natural := 64;/' rtl/core/mahoraga_pkg.vhd > $(BUILD_DIR)/gen64/mahoraga_pkg.vhd
	$(GHDL) -a $(GHDL_STD) --workdir=$(BUILD_DIR)/gen64 $(BUILD_DIR)/gen64/mahoraga_pkg.vhd
	@for f in $(filter-out rtl/core/mahoraga_pkg.vhd,$(RTL_FILES)); do \
		$(GHDL) -a $(GHDL_STD) --workdir=$(BUILD_DIR)/gen64 $$f || exit 1; \
	done
	$(GHDL) -e $(GHDL_STD) --workdir=$(BUILD_DIR)/gen64 mahoraga_top_min
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR)/gen64 mahoraga_top_min --stop-time=1ns
	@echo "=== [7/9] G_ALU_LATENCY=1 ==="
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) mahoraga_top_min -gG_ALU_LATENCY=1 --stop-time=1ns
	@echo "=== [8/9] G_PRIV_EN=true ==="
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) mahoraga_top_min -gG_PRIV_EN=true --stop-time=1ns
	@echo "=== [9/10] G_PRIV_EN=true, G_MMU_EN=true ==="
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) mahoraga_top_min -gG_PRIV_EN=true -gG_MMU_EN=true --stop-time=1ns
	@echo "=== [10/14] G_BUNDLE_W=64, NUM_BUSES=4, N_ALU_SWAR=1, N_LSU=1 ==="
	mkdir -p $(BUILD_DIR)/gen_b64
	sed -e 's/constant NUM_BUSES[[:space:]]*:[[:space:]]*natural[[:space:]]*:=[[:space:]]*8;/constant NUM_BUSES : natural := 4;/' \
	    -e 's/constant N_ALU_SWAR[[:space:]]*:[[:space:]]*natural[[:space:]]*:=[[:space:]]*2;/constant N_ALU_SWAR : natural := 1;/' \
	    -e 's/constant N_LSU[[:space:]]*:[[:space:]]*natural[[:space:]]*:=[[:space:]]*2;/constant N_LSU : natural := 1;/' \
	    rtl/core/mahoraga_pkg.vhd > $(BUILD_DIR)/gen_b64/mahoraga_pkg.vhd
	$(GHDL) -a $(GHDL_STD) --workdir=$(BUILD_DIR)/gen_b64 $(BUILD_DIR)/gen_b64/mahoraga_pkg.vhd
	@for f in $(filter-out rtl/core/mahoraga_pkg.vhd,$(RTL_FILES)); do \
		$(GHDL) -a $(GHDL_STD) --workdir=$(BUILD_DIR)/gen_b64 $$f || exit 1; \
	done
	$(GHDL) -e $(GHDL_STD) --workdir=$(BUILD_DIR)/gen_b64 mahoraga_top_min
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR)/gen_b64 mahoraga_top_min -gG_BUNDLE_W=64 --stop-time=1ns
	@echo "=== [11/14] XLEN=64 + Sv39 (G_PRIV_EN=true, G_MMU_EN=true) ==="
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR)/gen64 mahoraga_top_min -gG_PRIV_EN=true -gG_MMU_EN=true --stop-time=1ns
	@echo "=== [12/14] G_CACHE_EN=true (4 KiB I$/D$) ==="
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) mahoraga_top_min -gG_CACHE_EN=true -gG_ICACHE_KB=4 -gG_DCACHE_KB=4 --stop-time=1ns
	@echo "=== [13/14] G_ATOMIC_EN=true ==="
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) mahoraga_top_min -gG_ATOMIC_EN=true --stop-time=1ns
	@echo "=== [14/15] G_BP_EN=true, G_BTB_ENTRIES=64 ==="
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) mahoraga_top_min -gG_BP_EN=true -gG_BTB_ENTRIES=64 --stop-time=1ns
	@echo "=== [15/15] G_SMT_EN=true, G_PRIV_EN=true (Option C Split/Merge) ==="
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) mahoraga_top_min -gG_PRIV_EN=true -gG_SMT_EN=true --stop-time=1ns
	@echo "=== ALL 15 GENERIC CONFIGURATIONS COMPILED & ELABORATED CLEANLY ==="

test-priv: lint
	python3 tools/run_priv_test.py

test-arch-cfg: lint
	@echo "=== [1/2] MARCH_CFG0..3 lockstep (8-bus, G_BUNDLE_W=128) ==="
	python3 tools/asm/mahoraga_asm.py sw/tests/test_arch_discovery.s -o $(BUILD_DIR)/test_arch_cfg_128.hex --bundle-w 128
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) tb_mahoraga \
		-gG_IMEM_FILE=$(BUILD_DIR)/test_arch_cfg_128.hex \
		-gG_TRACE_FILE=$(BUILD_DIR)/test_arch_cfg_128_rtl.txt \
		-gG_MAX_CYCLES=200 -gG_BUNDLE_W=128
	python3 sim/golden/mahoraga_sim.py $(BUILD_DIR)/test_arch_cfg_128.hex \
		--bundle-w 128 --num-buses 8 -t $(BUILD_DIR)/test_arch_cfg_128_gld.txt --max-cycles 200
	python3 tools/trace_diff.py $(BUILD_DIR)/test_arch_cfg_128_rtl.txt $(BUILD_DIR)/test_arch_cfg_128_gld.txt
	@echo "=== [2/2] MARCH_CFG0..3 + compact 64-bit bundle lockstep (4-bus, G_BUNDLE_W=64) ==="
	mkdir -p $(BUILD_DIR)/gen_b64
	sed -e 's/constant NUM_BUSES[[:space:]]*:[[:space:]]*natural[[:space:]]*:=[[:space:]]*8;/constant NUM_BUSES : natural := 4;/' \
	    -e 's/constant N_ALU_SWAR[[:space:]]*:[[:space:]]*natural[[:space:]]*:=[[:space:]]*2;/constant N_ALU_SWAR : natural := 1;/' \
	    -e 's/constant N_LSU[[:space:]]*:[[:space:]]*natural[[:space:]]*:=[[:space:]]*2;/constant N_LSU : natural := 1;/' \
	    rtl/core/mahoraga_pkg.vhd > $(BUILD_DIR)/gen_b64/mahoraga_pkg.vhd
	$(GHDL) -a $(GHDL_STD) --workdir=$(BUILD_DIR)/gen_b64 $(BUILD_DIR)/gen_b64/mahoraga_pkg.vhd
	@for f in $(filter-out rtl/core/mahoraga_pkg.vhd,$(RTL_FILES)); do \
		$(GHDL) -a $(GHDL_STD) --workdir=$(BUILD_DIR)/gen_b64 $$f || exit 1; \
	done
	$(GHDL) -a $(GHDL_STD) --workdir=$(BUILD_DIR)/gen_b64 sim/tb/tb_mahoraga.vhd
	$(GHDL) -e $(GHDL_STD) --workdir=$(BUILD_DIR)/gen_b64 tb_mahoraga
	python3 tools/asm/mahoraga_asm.py sw/tests/test_arch_discovery.s -o $(BUILD_DIR)/test_arch_cfg_64.hex --bundle-w 64
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR)/gen_b64 tb_mahoraga \
		-gG_IMEM_FILE=$(BUILD_DIR)/test_arch_cfg_64.hex \
		-gG_TRACE_FILE=$(BUILD_DIR)/test_arch_cfg_64_rtl.txt \
		-gG_MAX_CYCLES=200 -gG_BUNDLE_W=64
	python3 sim/golden/mahoraga_sim.py $(BUILD_DIR)/test_arch_cfg_64.hex \
		--bundle-w 64 --num-buses 4 -t $(BUILD_DIR)/test_arch_cfg_64_gld.txt --max-cycles 200
	python3 tools/trace_diff.py $(BUILD_DIR)/test_arch_cfg_64_rtl.txt $(BUILD_DIR)/test_arch_cfg_64_gld.txt

test-b64: test-arch-cfg
	@echo "=== [1/3] 4-bus G_BUNDLE_W=64 full ISA + LSU0 store/load (zero-stall) ==="
	python3 tools/asm/mahoraga_asm.py sw/tests/test_b64_full.s -o $(BUILD_DIR)/test_b64_full.hex --bundle-w 64
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR)/gen_b64 tb_mahoraga \
		-gG_IMEM_FILE=$(BUILD_DIR)/test_b64_full.hex \
		-gG_TRACE_FILE=$(BUILD_DIR)/test_b64_full_rtl.txt \
		-gG_MAX_CYCLES=300 -gG_BUNDLE_W=64
	python3 sim/golden/mahoraga_sim.py $(BUILD_DIR)/test_b64_full.hex \
		--bundle-w 64 --num-buses 4 -t $(BUILD_DIR)/test_b64_full_gld.txt --max-cycles 300
	python3 tools/trace_diff.py $(BUILD_DIR)/test_b64_full_rtl.txt $(BUILD_DIR)/test_b64_full_gld.txt
	@echo "=== [2/3] 4-bus G_BUNDLE_W=64 full ISA + LSU0 (G_STALL_STRESS=true) ==="
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR)/gen_b64 tb_mahoraga \
		-gG_IMEM_FILE=$(BUILD_DIR)/test_b64_full.hex \
		-gG_TRACE_FILE=$(BUILD_DIR)/test_b64_full_st.txt \
		-gG_MAX_CYCLES=800 -gG_BUNDLE_W=64 -gG_STALL_STRESS=true -gG_STALL_SEED=44257
	python3 -c "a=[l.split()[1:] for l in open('$(BUILD_DIR)/test_b64_full_rtl.txt') if 'VAL=1' in l]; b=[l.split()[1:] for l in open('$(BUILD_DIR)/test_b64_full_st.txt') if 'VAL=1' in l]; assert a==b, f'Stall mismatch: {len(a)} vs {len(b)}'; print(f'[test-b64] STALL-STRESS PASS ({len(a)} VAL=1 bundles matched)')"
	@echo "=== [3/3] 4-bus G_BUNDLE_W=64 + Sv32 MMU lockstep ==="
	python3 tools/asm/mahoraga_asm.py sw/tests/test_b64_mmu.s -o $(BUILD_DIR)/test_b64_mmu.hex --bundle-w 64
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR)/gen_b64 tb_mahoraga \
		-gG_IMEM_FILE=$(BUILD_DIR)/test_b64_mmu.hex \
		-gG_TRACE_FILE=$(BUILD_DIR)/test_b64_mmu_rtl.txt \
		-gG_MAX_CYCLES=300 -gG_BUNDLE_W=64 -gG_PRIV_EN=true -gG_MMU_EN=true -gG_TLB_ENTRIES=16
	python3 sim/golden/mahoraga_sim.py $(BUILD_DIR)/test_b64_mmu.hex \
		--bundle-w 64 --num-buses 4 --priv --mmu -t $(BUILD_DIR)/test_b64_mmu_gld.txt --max-cycles 300
	python3 tools/trace_diff.py $(BUILD_DIR)/test_b64_mmu_rtl.txt $(BUILD_DIR)/test_b64_mmu_gld.txt

test-mmu: lint
	python3 tools/run_mmu_test.py

test-sv39: lint
	@echo "=== [1/2] XLEN=64 Sv39 MMU (4K/2M/1G, RO fault, non-canonical VA, zero-stall) ==="
	mkdir -p $(BUILD_DIR)/gen64
	sed 's/constant XLEN[[:space:]]*:[[:space:]]*natural[[:space:]]*:=[[:space:]]*32;/constant XLEN : natural := 64;/' rtl/core/mahoraga_pkg.vhd > $(BUILD_DIR)/gen64/mahoraga_pkg.vhd
	$(GHDL) -a $(GHDL_STD) --workdir=$(BUILD_DIR)/gen64 $(BUILD_DIR)/gen64/mahoraga_pkg.vhd
	@for f in $(filter-out rtl/core/mahoraga_pkg.vhd,$(RTL_FILES)); do \
		$(GHDL) -a $(GHDL_STD) --workdir=$(BUILD_DIR)/gen64 $$f || exit 1; \
	done
	$(GHDL) -a $(GHDL_STD) --workdir=$(BUILD_DIR)/gen64 sim/tb/tb_sv39.vhd
	$(GHDL) -e $(GHDL_STD) --workdir=$(BUILD_DIR)/gen64 tb_sv39
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR)/gen64 tb_sv39 -gG_STALL_STRESS=false
	@echo "=== [2/2] XLEN=64 Sv39 MMU (G_STALL_STRESS=true) ==="
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR)/gen64 tb_sv39 -gG_STALL_STRESS=true -gG_STALL_SEED=47836

test-cache: lint
	@echo "=== [1/2] I$/D$ + FENCE.I (G_CACHE_EN=true, zero-stall) ==="
	python3 tools/asm/mahoraga_asm.py sw/tests/test_cache_fencei.s -o $(BUILD_DIR)/test_cache_fencei.hex
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) tb_mahoraga \
		-gG_IMEM_FILE=$(BUILD_DIR)/test_cache_fencei.hex \
		-gG_TRACE_FILE=$(BUILD_DIR)/test_cache_rtl.txt \
		-gG_MAX_CYCLES=4000 -gG_CACHE_EN=true -gG_ICACHE_KB=4 -gG_DCACHE_KB=4
	@echo "=== [2/2] I$/D$ + FENCE.I (G_CACHE_EN=true, G_STALL_STRESS=true) ==="
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) tb_mahoraga \
		-gG_IMEM_FILE=$(BUILD_DIR)/test_cache_fencei.hex \
		-gG_TRACE_FILE=$(BUILD_DIR)/test_cache_st.txt \
		-gG_MAX_CYCLES=8000 -gG_CACHE_EN=true -gG_ICACHE_KB=4 -gG_DCACHE_KB=4 \
		-gG_STALL_STRESS=true -gG_STALL_SEED=44257
	python3 -c "a=[l.split()[1:] for l in open('$(BUILD_DIR)/test_cache_rtl.txt') if 'VAL=1' in l]; b=[l.split()[1:] for l in open('$(BUILD_DIR)/test_cache_st.txt') if 'VAL=1' in l]; assert len(a)>0 and a==b, f'Cache stall mismatch: {len(a)} vs {len(b)}'; print(f'[test-cache] PASS ({len(a)} VAL=1 bundles matched across zero-stall and stall-stress)')"

test-atomic-plic: lint
	@echo "=== [1/2] Hardware Atomics LR.W/SC.W + trap invalidation (G_ATOMIC_EN=true) ==="
	python3 tools/asm/mahoraga_asm.py sw/tests/test_atomic.s -o $(BUILD_DIR)/test_atomic.hex
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) tb_mahoraga \
		-gG_IMEM_FILE=$(BUILD_DIR)/test_atomic.hex \
		-gG_TRACE_FILE=$(BUILD_DIR)/test_atomic_rtl.txt \
		-gG_MAX_CYCLES=400 -gG_PRIV_EN=true -gG_ATOMIC_EN=true
	@echo "=== [2/2] PLIC priority arbitration, threshold & claim/complete ==="
	$(GHDL) -a $(GHDL_STD) --workdir=$(BUILD_DIR) sim/tb/tb_plic.vhd
	$(GHDL) -e $(GHDL_STD) --workdir=$(BUILD_DIR) tb_plic
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) tb_plic

test-bp: lint
	@echo "=== Branch Predictor (G_BP_EN=false vs G_BP_EN=true, G_BTB_ENTRIES=64) ==="
	python3 tools/asm/mahoraga_asm.py sw/tests/test_bp_loop.s -o $(BUILD_DIR)/test_bp_loop.hex
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) tb_mahoraga \
		-gG_IMEM_FILE=$(BUILD_DIR)/test_bp_loop.hex \
		-gG_TRACE_FILE=$(BUILD_DIR)/test_bp_off.txt \
		-gG_MAX_CYCLES=1000 -gG_BP_EN=false
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) tb_mahoraga \
		-gG_IMEM_FILE=$(BUILD_DIR)/test_bp_loop.hex \
		-gG_TRACE_FILE=$(BUILD_DIR)/test_bp_on.txt \
		-gG_MAX_CYCLES=1000 -gG_BP_EN=true -gG_BTB_ENTRIES=64
	python3 -c "off=len([l for l in open('$(BUILD_DIR)/test_bp_off.txt') if l.strip()]); on=len([l for l in open('$(BUILD_DIR)/test_bp_on.txt') if l.strip()]); assert on < off, f'BP did not reduce cycles: on={on} off={off}'; print(f'[test-bp] PASS (G_BP_EN=false: {off} cyc -> G_BP_EN=true: {on} cyc, saved {off-on} cycles)')"

test-smt: lint
	@echo "=== [1/4] Option C Split/Merge SMT unit TB (zero-stall) ==="
	$(GHDL) -a $(GHDL_STD) --workdir=$(BUILD_DIR) sim/tb/tb_smt.vhd
	$(GHDL) -e $(GHDL_STD) --workdir=$(BUILD_DIR) tb_smt
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) tb_smt -gG_STALL_STRESS=false
	@echo "=== [2/4] Option C Split/Merge SMT unit TB (G_STALL_STRESS=true) ==="
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) tb_smt -gG_STALL_STRESS=true
	@echo "=== [3/4] End-to-end full-core SMT dual-IMEM (zero-stall) ==="
	python3 tools/asm/mahoraga_asm.py sw/tests/test_smt_core.s -o $(BUILD_DIR)/test_smt_core.hex
	$(GHDL) -a $(GHDL_STD) --workdir=$(BUILD_DIR) sim/tb/tb_smt_dual_stream.vhd
	$(GHDL) -e $(GHDL_STD) --workdir=$(BUILD_DIR) tb_smt_dual_stream
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) tb_smt_dual_stream \
		-gG_IMEM_FILE=$(BUILD_DIR)/test_smt_core.hex -gG_STALL_STRESS=false
	@echo "=== [4/4] End-to-end full-core SMT dual-IMEM (G_STALL_STRESS=true) ==="
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) tb_smt_dual_stream \
		-gG_IMEM_FILE=$(BUILD_DIR)/test_smt_core.hex -gG_STALL_STRESS=true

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

test-stalls: lint
	@for t in $(TESTS); do \
		echo "=== Stall stress test: $$t (seed 0xACE1) ==="; \
		python3 tools/asm/mahoraga_asm.py sw/tests/$$t.s -o $(BUILD_DIR)/$$t.hex || exit 1; \
		$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) tb_mahoraga \
			-gG_IMEM_FILE=$(BUILD_DIR)/$$t.hex -gG_TRACE_FILE=$(BUILD_DIR)/$${t}_ns.txt \
			-gG_STALL_STRESS=false -gG_MAX_CYCLES=10000 || exit 1; \
		$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) tb_mahoraga \
			-gG_IMEM_FILE=$(BUILD_DIR)/$$t.hex -gG_TRACE_FILE=$(BUILD_DIR)/$${t}_st.txt \
			-gG_STALL_STRESS=true -gG_STALL_SEED=44257 -gG_MAX_CYCLES=20000 || exit 1; \
		python3 -c "a=[' '.join(l.split()[1:]) for l in open('$(BUILD_DIR)/$${t}_ns.txt') if 'VAL=1' in l]; b=[' '.join(l.split()[1:]) for l in open('$(BUILD_DIR)/$${t}_st.txt') if 'VAL=1' in l]; assert a==b, f'Stall mismatch in $$t ({len(a)} vs {len(b)})'; print(f'[stall-stress] $$t PASS ({len(a)} valid bundles identical)')"; \
	done
	@echo "=== Stall stress test: adapt_rv32i_emu (seeds 0xACE1 & 0x55AA) ==="
	python3 tools/asm/mahoraga_asm.py sw/benchmarks/adapt_rv32i_emu.s -o $(BUILD_DIR)/adapt_rv32i_emu.hex
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) tb_mahoraga \
		-gG_IMEM_FILE=$(BUILD_DIR)/adapt_rv32i_emu.hex -gG_TRACE_FILE=$(BUILD_DIR)/emu_ns.txt \
		-gG_STALL_STRESS=false -gG_MAX_CYCLES=100000
	@for s in 44257 21930; do \
		$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) tb_mahoraga \
			-gG_IMEM_FILE=$(BUILD_DIR)/adapt_rv32i_emu.hex -gG_TRACE_FILE=$(BUILD_DIR)/emu_st_$${s}.txt \
			-gG_STALL_STRESS=true -gG_STALL_SEED=$$s -gG_MAX_CYCLES=300000 || exit 1; \
		python3 -c "a=[' '.join(l.split()[1:]) for l in open('$(BUILD_DIR)/emu_ns.txt') if 'VAL=1' in l]; b=[' '.join(l.split()[1:]) for l in open('$(BUILD_DIR)/emu_st_$${s}.txt') if 'VAL=1' in l]; assert a==b, f'Stall mismatch emu seed=$$s ({len(a)} vs {len(b)})'; print(f'[stall-stress] adapt_rv32i_emu seed=$$s PASS ({len(a)} valid bundles identical)')"; \
	done

test-realtime: lint
	@echo "=== Real-time zero-jitter test: VGA 640x480@60Hz (50 MHz) ==="
	python3 tools/asm/mahoraga_asm.py sw/benchmarks/rt_vga_timing.s -o $(BUILD_DIR)/rt_vga.hex
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) tb_mahoraga \
		-gG_IMEM_FILE=$(BUILD_DIR)/rt_vga.hex -gG_TRACE_FILE=$(BUILD_DIR)/rt_vga_rtl.txt \
		-gG_MAX_CYCLES=10000
	python3 tools/check_realtime.py vga $(BUILD_DIR)/rt_vga_rtl.txt
	@echo "=== Real-time zero-jitter test: WS2812B 800kHz (100 MHz) ==="
	python3 tools/asm/mahoraga_asm.py sw/benchmarks/rt_ws2812b.s -o $(BUILD_DIR)/rt_ws2812b.hex
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) tb_mahoraga \
		-gG_IMEM_FILE=$(BUILD_DIR)/rt_ws2812b.hex -gG_TRACE_FILE=$(BUILD_DIR)/rt_ws2812b_rtl.txt \
		-gG_MAX_CYCLES=10000
	python3 tools/check_realtime.py ws2812b $(BUILD_DIR)/rt_ws2812b_rtl.txt

test-verif: lint
	python3 tools/verif/mahoraga_crv.py --seeds 20 --blocks 44

fast-sim: | $(BUILD_DIR)
	gcc -std=c11 -O3 -Wall -Wextra sim/fast/mahoraga_fast_sim.c -o $(BUILD_DIR)/mahoraga_fast_sim

fast64-sim: | $(BUILD_DIR)
	gcc -std=c11 -O3 -Wall -Wextra sim/fast/mahoraga64_fast_sim.c -o $(BUILD_DIR)/mahoraga64_fast_sim

test-fast64: fast64-sim
	@echo "=== Native-64 (XLEN=64, 4-bus, G_BUNDLE_W=64) GHDL vs mahoraga64_fast_sim ==="
	mkdir -p $(BUILD_DIR)/gen_m64
	sed -e 's/constant XLEN           : natural := 32;/constant XLEN           : natural := 64;/' \
	    -e 's/constant NUM_BUSES      : natural := 8;/constant NUM_BUSES      : natural := 4;/' \
	    -e 's/constant N_ALU_SWAR     : natural := 2;/constant N_ALU_SWAR     : natural := 1;/' \
	    -e 's/constant N_LSU          : natural := 2;/constant N_LSU          : natural := 1;/' \
	    rtl/core/mahoraga_pkg.vhd > $(BUILD_DIR)/gen_m64/mahoraga_pkg.vhd
	$(GHDL) -a $(GHDL_STD) --workdir=$(BUILD_DIR)/gen_m64 $(BUILD_DIR)/gen_m64/mahoraga_pkg.vhd
	@for f in $(filter-out rtl/core/mahoraga_pkg.vhd,$(RTL_FILES)); do \
		$(GHDL) -a $(GHDL_STD) --workdir=$(BUILD_DIR)/gen_m64 $$f || exit 1; \
	done
	$(GHDL) -a $(GHDL_STD) --workdir=$(BUILD_DIR)/gen_m64 sim/tb/tb_mahoraga.vhd
	$(GHDL) -e $(GHDL_STD) --workdir=$(BUILD_DIR)/gen_m64 tb_mahoraga
	python3 tools/asm/mahoraga_asm.py sw/tests/test_b64_full.s -o $(BUILD_DIR)/test_m64.hex --bundle-w 64
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR)/gen_m64 tb_mahoraga \
		-gG_IMEM_FILE=$(BUILD_DIR)/test_m64.hex \
		-gG_TRACE_FILE=$(BUILD_DIR)/test_m64_rtl.txt \
		-gG_MAX_CYCLES=300 -gG_BUNDLE_W=64
	$(BUILD_DIR)/mahoraga64_fast_sim --hex $(BUILD_DIR)/test_m64.hex \
		--max-cycles 300 --trace $(BUILD_DIR)/test_m64_fast.txt
	python3 -c "p=lambda s: dict(x.split('=') for x in s.split()); r=[(d['PC'].lower(),d['RFWE'],d['RFWA'],d['RFWD'].lower()) for d in (p(l) for l in open('$(BUILD_DIR)/test_m64_rtl.txt') if 'VAL=1' in l)]; f=[(d['PC'].lower(),d['RFWE'],d['RFWA'],d['RFWD'].lower()) for d in (p(l) for l in open('$(BUILD_DIR)/test_m64_fast.txt') if l.strip())]; assert r==f, f'Mismatch: '+str(next((i,r[i],f[i]) for i in range(min(len(r),len(f))) if r[i]!=f[i])) if len(r)==len(f) else f'Len {len(r)} vs {len(f)}'; print(f'[test-fast64] XLEN=64 G_BUNDLE_W=64 1:1 LOCKSTEP PASS ({len(r)} valid bundles)')"

test-linux-soc: lint fast-sim
	@echo "=== Linux SoC 3-way lockstep (GHDL vs Golden vs Fast Sim) ==="
	python3 tools/asm/mahoraga_asm.py sw/linux/rv32ima_linux_emu.s -o $(BUILD_DIR)/rv32ima_linux_emu.hex
	$(GHDL) -a $(GHDL_STD) --workdir=$(BUILD_DIR) rtl/soc/clint.vhd rtl/soc/uart_8250.vhd rtl/soc/mahoraga_linux_soc.vhd sim/tb/tb_mahoraga_linux_soc.vhd
	$(GHDL) -e $(GHDL_STD) --workdir=$(BUILD_DIR) tb_mahoraga_linux_soc
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) tb_mahoraga_linux_soc \
		-gG_IMEM_FILE=$(BUILD_DIR)/rv32ima_linux_emu.hex \
		-gG_EXT_RAM_FILE=sw/linux/test_rv32ima_contract.hex \
		-gG_UART_FILE=$(BUILD_DIR)/linux_soc_uart_rtl.txt \
		-gG_TRACE_FILE=$(BUILD_DIR)/linux_soc_rtl.txt \
		-gG_MAX_CYCLES=50000 \
		-gG_ALU_LATENCY=1
	python3 sim/golden/mahoraga_sim.py $(BUILD_DIR)/rv32ima_linux_emu.hex \
		--alu-lat 1 --linux-soc --ext-ram sw/linux/test_rv32ima_contract.hex \
		--uart-out $(BUILD_DIR)/linux_soc_uart_gld.txt -t $(BUILD_DIR)/linux_soc_gld.txt --max-cycles 50000
	$(BUILD_DIR)/mahoraga_fast_sim $(BUILD_DIR)/rv32ima_linux_emu.hex \
		--alu-lat 1 --linux-soc --ext-ram sw/linux/test_rv32ima_contract.hex \
		--uart-out $(BUILD_DIR)/linux_soc_uart_fast.txt --trace $(BUILD_DIR)/linux_soc_fast.txt --max-cycles 50000
	python3 -c "r=[l.split()[:3] for l in open('$(BUILD_DIR)/linux_soc_rtl.txt') if l.strip()]; g=[l.split()[:3] for l in open('$(BUILD_DIR)/linux_soc_gld.txt') if l.strip()]; f=[l.split()[:3] for l in open('$(BUILD_DIR)/linux_soc_fast.txt') if l.strip()]; assert r==g==f, f'Trace mismatch: RTL={len(r)} GLD={len(g)} FAST={len(f)}'; ur=open('$(BUILD_DIR)/linux_soc_uart_rtl.txt').read(); ug=open('$(BUILD_DIR)/linux_soc_uart_gld.txt').read(); uf=open('$(BUILD_DIR)/linux_soc_uart_fast.txt').read(); assert ur==ug==uf=='MAHORAGA_LINUX_OK\n', f'UART mismatch: {ur!r} {ug!r} {uf!r}'; print(f'[test-linux-soc] 3-WAY LOCKSTEP PASS ({len(r)} cycles, UART={ur.strip()!r})')"

test-linux-sv32: lint fast-sim
	@echo "=== Linux Sv32 SoC 3-way lockstep (GHDL vs Golden vs Fast Sim) ==="
	python3 tools/asm/mahoraga_asm.py sw/linux/rv32ima_sv32_emu.s -o $(BUILD_DIR)/rv32ima_sv32_emu.hex
	$(GHDL) -a $(GHDL_STD) --workdir=$(BUILD_DIR) rtl/soc/clint.vhd rtl/soc/uart_8250.vhd rtl/soc/mahoraga_linux_soc.vhd sim/tb/tb_mahoraga_linux_soc.vhd
	$(GHDL) -e $(GHDL_STD) --workdir=$(BUILD_DIR) tb_mahoraga_linux_soc
	$(GHDL) -r $(GHDL_STD) --workdir=$(BUILD_DIR) tb_mahoraga_linux_soc \
		-gG_IMEM_FILE=$(BUILD_DIR)/rv32ima_sv32_emu.hex \
		-gG_EXT_RAM_FILE=sw/linux/test_rv32ima_sv32_contract.hex \
		-gG_UART_FILE=$(BUILD_DIR)/linux_sv32_uart_rtl.txt \
		-gG_TRACE_FILE=$(BUILD_DIR)/linux_sv32_rtl.txt \
		-gG_IMEM_ADDR_W=11 \
		-gG_DMEM_ADDR_W=14 \
		-gG_MAX_CYCLES=100000 \
		-gG_ALU_LATENCY=1
	python3 sim/golden/mahoraga_sim.py $(BUILD_DIR)/rv32ima_sv32_emu.hex \
		--imem-depth 2048 --dmem-depth 16384 \
		--alu-lat 1 --linux-soc --ext-ram sw/linux/test_rv32ima_sv32_contract.hex \
		--uart-out $(BUILD_DIR)/linux_sv32_uart_gld.txt -t $(BUILD_DIR)/linux_sv32_gld.txt --max-cycles 100000
	$(BUILD_DIR)/mahoraga_fast_sim $(BUILD_DIR)/rv32ima_sv32_emu.hex \
		--dmem-words 16384 \
		--alu-lat 1 --linux-soc --ext-ram sw/linux/test_rv32ima_sv32_contract.hex \
		--uart-out $(BUILD_DIR)/linux_sv32_uart_fast.txt --trace $(BUILD_DIR)/linux_sv32_fast.txt --max-cycles 100000
	python3 -c "r=[l.split()[:3] for l in open('$(BUILD_DIR)/linux_sv32_rtl.txt') if l.strip()]; g=[l.split()[:3] for l in open('$(BUILD_DIR)/linux_sv32_gld.txt') if l.strip()]; f=[l.split()[:3] for l in open('$(BUILD_DIR)/linux_sv32_fast.txt') if l.strip()]; assert r==g==f, f'Trace mismatch: RTL={len(r)} GLD={len(g)} FAST={len(f)}'; ur=open('$(BUILD_DIR)/linux_sv32_uart_rtl.txt').read(); ug=open('$(BUILD_DIR)/linux_sv32_uart_gld.txt').read(); uf=open('$(BUILD_DIR)/linux_sv32_uart_fast.txt').read(); assert ur==ug==uf=='MAHORAGA_SV32_OK\n', f'UART mismatch: {ur!r} {ug!r} {uf!r}'; print(f'[test-linux-sv32] 3-WAY LOCKSTEP PASS ({len(r)} cycles, UART={ur.strip()!r})')"

eval-sim:
	python3 sw/benchmarks/baselines/run_arena_sim.py

eval-synth:
	python3 sw/benchmarks/baselines/run_arena_synth.py

clean:
	rm -rf $(BUILD_DIR) *.ghw *.vcd work-obj08.cf __pycache__
	find . -type d -name '__pycache__' -exec rm -rf {} +
