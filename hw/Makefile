# SPDX-License-Identifier: CERN-OHL-S-2.0
# Copyright (C) 2026 Taeho Lee
#
# This source describes Open Hardware and is licensed under the CERN-OHL-P v2.
# You may redistribute and modify this documentation and make products using
# it under the terms of the CERN-OHL-P v2 (https://cern.ch/cern-ohl). This
# documentation is distributed WITHOUT ANY EXPRESS OR IMPLIED WARRANTY,
# INCLUDING OF MERCHANTABILITY, SATISFACTORY QUALITY AND FITNESS FOR A
# PARTICULAR PURPOSE. Please see the CERN-OHL-P v2 for applicable conditions.
#
# Tagma hardware verification targets.
#
# Mirrors the Makefile pattern in ssccs/poc/baremetal_riscv/sv:
# simulation with Verilator, synthesis with Yosys, reports as artifacts.
#
# Usage:
#   make sim            # exhaustive Verilator simulation (formula mode)
#   make sim-golden     # Verilator simulation against golden anchors
#   make sim-pipe       # pipelined decoder, one code point per clock
#   make sim-trace      # golden simulation with VCD activity trace
#   make sim-trace-demo # demo top at the board clock, port-level VCD for power
#   make sim-store      # segment store read/write over all 11,172 slots
#   make sim-compose    # compose over all 32^3 axis combinations (formula mode)
#   make sim-compose-golden  # compose against the golden anchors
#   make sim-dist       # distance over 2 x 11,172 pairs (formula mode)
#   make sim-dist-golden     # distance against the golden anchors
#   make sim-demo       # demo top over all 65,536 code points (formula mode)
#   make sim-anchor     # per-value anchor comparison, pass and swap fixtures
#   make pnr            # place and route for BOARD, default lp384
#   make pnr BOARD=icesugar_pro   # place and route the ECP5 bring-up design
#   make pnr BOARD=icesugar_pro DESIGN=tagma_demo   # place and route the demo
#   make pnr BOARD=icesugar_pro DESIGN=verify   # on-device checksum image
#   make pnr BOARD=icesugar_pro DESIGN=anchor ANCHOR_ROM=f # per-value anchor image
#   make board-verify   # read the verdict off the board through the debugger
#   make sim-pnr        # demo top against the placed-and-routed bitstream
#   make sim-pnr-lp384  # the LP384 placed netlist against the RTL
#   make golden-export  # regenerate golden anchors from tagma_core
#   make golden-check   # Python consistency gate on the golden file
#   make gatesim        # gate-level netlist simulation against golden anchors
#   make gatesim-compose  # compose gate netlist against the golden anchors
#   make gatesim-dist     # distance gate netlist against the golden anchors
#   make equiv          # formal equivalence: RTL vs gate netlist for every unit
#   make synth          # Yosys generic, gate-level, and iCE40 reports
#   make check          # every sim channel + golden-check + gatesim + equiv + synth + PnR
#   make visuals        # render the Sky130 layout (visuals/out, gitignored)
#   make visuals-stack  # the six metal layers as separate plates, for the 3D view
#   make clean

SIM   ?= verilator
YOSYS ?= yosys

# Hardware target for pnr. The constraint format and the whole toolchain differ
# per board, so the flow is selected by name inside synth/yosys/run_pnr.sh.
BOARD ?= lp384
# Design built for a board that carries more than one. The LP384 case ignores it.
DESIGN ?= bringup
# 1 builds only the simulation netlist for the LP384 channel; the default 0 also
# writes the timing report, the bitstream, and the recovery record.
NETLIST_ONLY ?= 0

# The board verification reads pins through the iCELink, so it takes the
# icesprog built from the icesugar repository rather than a vendored copy.
ICESPROG ?= icesprog
BOARD_VERIFY_ARGS ?=

RTL = rtl/tagma_decoder.v
TB  = rtl/tagma_decoder_tb.v

STORE_RTL = rtl/tagma_segment_store.v
STORE_TB  = rtl/tagma_segment_store_tb.v

COMPOSE_RTL = rtl/tagma_compose.v
COMPOSE_TB  = rtl/tagma_compose_tb.v

DIST_RTL = rtl/tagma_dist.v
DIST_TB  = rtl/tagma_dist_tb.v

DEMO_RTL = rtl/demo/tagma_demo_top.v
DEMO_TB  = rtl/demo/tagma_demo_top_tb.v
# Recovered from the placed-and-routed .asc by run_pnr.sh (icebox_vlog).
ASC      = synth/yosys/out/upduino31/tagma_demo_top_postpnr.v
PLACED   = synth/yosys/out/lp384/tagma_demo_top_placed.v
# Derived from the installed ice40 cell model, with its z fallbacks removed.
PLACED_CELLS = synth/yosys/out/lp384/cells_sim_2state.v

OBJ_DIR = obj_dir
GOLDEN  = rtl/golden_anchors.hex

# Verilator build output is split: the compiler command spam (stdout) goes
# to a per-target log in the object dir, warnings and errors (stderr) stay
# visible, the version/walltime tail is echoed on success, and the full log
# is dumped if the build fails. The simulation run itself always prints its
# PASS/FAIL line.
VERILATE = $(SIM) --binary --timing -Wall --top-module tagma_decoder_tb
VERILATE_STORE = $(SIM) --binary --timing -Wall --top-module tagma_segment_store_tb
VERILATE_COMPOSE = $(SIM) --binary --timing -Wall --top-module tagma_compose_tb
VERILATE_DIST = $(SIM) --binary --timing -Wall --top-module tagma_dist_tb
VERILATE_DEMO = $(SIM) --binary --timing -Wall --top-module tagma_demo_top_tb

PIPE_RTL = rtl/tagma_decoder_pipe.v
PIPE_TB  = rtl/tagma_decoder_pipe_tb.v
VERILATE_PIPE = $(SIM) --binary --timing -Wall --top-module tagma_decoder_pipe_tb

# The per-value anchor comparison. The ROM is an anchor file, so the fixtures
# are generated from the one tagma_core writes rather than stored.
ANCHOR_RTL  = rtl/tagma_anchor_verify_top.v
ANCHOR_TB   = rtl/tagma_anchor_verify_tb.v
ANCHOR_PASS = synth/yosys/out/anchor_fixture_pass.hex
ANCHOR_SWAP = synth/yosys/out/anchor_fixture_swap.hex
VERILATE_ANCHOR = $(SIM) --binary --timing -Wall --top-module tagma_anchor_verify_tb
# The top states its power-on state as declaration initialisers, which is how
# this flow carries a register value into the bitstream, and Verilator reports
# each one as PROCASSINIT. Naming that warning would break the Verilators that
# predate it, so this channel keeps its warnings visible and non-fatal, the way
# ASC_LINT does for the recovered netlist.
ANCHOR_LINT = -Wno-fatal

# The recovered netlist keeps no names for the logic it flattens into, so it
# trips UNUSEDSIGNAL, and it carries no timescale, so it trips TIMESCALEMOD.
# Both names exist in every Verilator the project has run, so naming them is
# safe. The rest is left non-fatal on purpose: newer releases add warnings an
# older one does not know (PROCASSINIT on the recovered register initialisers,
# for one), and passing an unknown name to an older release is itself an error,
# which is how the first version of this target broke the hw job. The
# functional check is the comparison against the RTL, and the RTL keeps its
# full lint in sim-demo.
ASC_LINT = -Wno-IMPLICIT -Wno-PINMISSING -Wno-UNUSEDSIGNAL -Wno-TIMESCALEMOD -Wno-fatal

# Verilator redirects its build log into the object dir, which is a
# generated (gitignored) directory: ensure it exists before any sim target
# runs, including in a fresh checkout or Docker build.
$(OBJ_DIR):
	mkdir -p $@

.PHONY: all sim sim-golden sim-pipe sim-trace sim-trace-demo sim-store sim-compose sim-compose-golden sim-dist sim-dist-golden sim-demo sim-anchor anchor-fixtures sim-pnr sim-pnr-lp384 pnr board-verify golden-export golden-check pad-check gatesim gatesim-compose gatesim-dist equiv synth coverage coverage-summary report visuals visuals-stack check clean

all: check

sim: $(RTL) $(TB) | $(OBJ_DIR)
	@echo "--- verilator: tb_sim (formula mode) ---"
	@$(VERILATE) $(TB) $(RTL) -o tb_sim \
		> $(OBJ_DIR)/build_tb_sim.log 2> $(OBJ_DIR)/build_tb_sim.err \
		|| { echo "verilator build failed:"; cat $(OBJ_DIR)/build_tb_sim.log $(OBJ_DIR)/build_tb_sim.err; exit 1; }
	@if test -s $(OBJ_DIR)/build_tb_sim.err; then echo "verilator warnings:"; cat $(OBJ_DIR)/build_tb_sim.err; fi
	@tail -3 $(OBJ_DIR)/build_tb_sim.log
	@rm -f $(OBJ_DIR)/build_tb_sim.err
	@./$(OBJ_DIR)/tb_sim

sim-golden: golden-export $(RTL) $(TB) | $(OBJ_DIR)
	@echo "--- verilator: tb_golden (golden anchors) ---"
	@$(VERILATE) -DGOLDEN_CHECK $(TB) $(RTL) -o tb_golden \
		> $(OBJ_DIR)/build_tb_golden.log 2> $(OBJ_DIR)/build_tb_golden.err \
		|| { echo "verilator build failed:"; cat $(OBJ_DIR)/build_tb_golden.log $(OBJ_DIR)/build_tb_golden.err; exit 1; }
	@if test -s $(OBJ_DIR)/build_tb_golden.err; then echo "verilator warnings:"; cat $(OBJ_DIR)/build_tb_golden.err; fi
	@tail -3 $(OBJ_DIR)/build_tb_golden.log
	@rm -f $(OBJ_DIR)/build_tb_golden.err
	@cd rtl && ../$(OBJ_DIR)/tb_golden

sim-pipe: $(PIPE_RTL) $(PIPE_TB) $(RTL) | $(OBJ_DIR)
	@echo "--- verilator: tb_pipe (streaming) ---"
	@$(VERILATE_PIPE) $(PIPE_TB) $(PIPE_RTL) $(RTL) -o tb_pipe \
		> $(OBJ_DIR)/build_tb_pipe.log 2> $(OBJ_DIR)/build_tb_pipe.err \
		|| { echo "verilator build failed:"; cat $(OBJ_DIR)/build_tb_pipe.log $(OBJ_DIR)/build_tb_pipe.err; exit 1; }
	@if test -s $(OBJ_DIR)/build_tb_pipe.err; then echo "verilator warnings:"; cat $(OBJ_DIR)/build_tb_pipe.err; fi
	@tail -3 $(OBJ_DIR)/build_tb_pipe.log
	@rm -f $(OBJ_DIR)/build_tb_pipe.err
	@./$(OBJ_DIR)/tb_pipe

# The pair of fixtures is the negative control: the same multiset of packs, so a
# sum over them is identical, and only the untouched file is the one the decoder
# agrees with. A checksum image cannot tell them apart; this channel must.
anchor-fixtures: $(GOLDEN)
	@echo "--- fixtures: the anchors, and the same anchors with two packs exchanged ---"
	@python3 tools/anchor_fixtures.py synth/yosys/out

sim-anchor: anchor-fixtures $(ANCHOR_RTL) $(ANCHOR_TB) $(PIPE_RTL) | $(OBJ_DIR)
	@count=$$(grep -cE '^[0-9A-Fa-f]+$$' $(ANCHOR_PASS)); \
	echo "--- verilator: tb_anchor over $$count lines ---"; \
	$(VERILATE_ANCHOR) -DSIM $(ANCHOR_LINT) -GCOUNT=$$count $(ANCHOR_TB) $(ANCHOR_RTL) $(PIPE_RTL) -o tb_anchor \
		> $(OBJ_DIR)/build_tb_anchor.log 2> $(OBJ_DIR)/build_tb_anchor.err \
		|| { echo "verilator build failed:"; cat $(OBJ_DIR)/build_tb_anchor.log $(OBJ_DIR)/build_tb_anchor.err; exit 1; }; \
	if test -s $(OBJ_DIR)/build_tb_anchor.err; then echo "verilator warnings:"; cat $(OBJ_DIR)/build_tb_anchor.err; fi; \
	tail -3 $(OBJ_DIR)/build_tb_anchor.log; \
	rm -f $(OBJ_DIR)/build_tb_anchor.err; \
	echo "--- the lines the reference wrote ---"; \
	./$(OBJ_DIR)/tb_anchor +rom=$(ANCHOR_PASS) +expect=1; \
	echo "--- the same lines with two packs exchanged ---"; \
	./$(OBJ_DIR)/tb_anchor +rom=$(ANCHOR_SWAP) +expect=0

sim-trace-demo: $(DEMO_RTL) $(RTL) $(DEMO_TB) | $(OBJ_DIR)
	@echo "--- verilator: tb_demo_trace (board clock, VCD activity trace) ---"
	@$(VERILATE_DEMO) -DTRACE -DTRACE_CLK12 --trace $(DEMO_TB) $(DEMO_RTL) $(RTL) -o tb_demo_trace \
		> $(OBJ_DIR)/build_tb_demo_trace.log 2> $(OBJ_DIR)/build_tb_demo_trace.err \
		|| { echo "verilator build failed:"; cat $(OBJ_DIR)/build_tb_demo_trace.log $(OBJ_DIR)/build_tb_demo_trace.err; exit 1; }
	@if test -s $(OBJ_DIR)/build_tb_demo_trace.err; then echo "verilator warnings:"; cat $(OBJ_DIR)/build_tb_demo_trace.err; fi
	@tail -3 $(OBJ_DIR)/build_tb_demo_trace.log
	@rm -f $(OBJ_DIR)/build_tb_demo_trace.err
	@cd rtl && ../$(OBJ_DIR)/tb_demo_trace
	@echo "trace: rtl/trace_demo.vcd"

sim-trace: $(RTL) $(TB) | $(OBJ_DIR)
	@echo "--- verilator: tb_trace (VCD activity trace) ---"
	@$(VERILATE) -DTRACE --trace $(TB) $(RTL) -o tb_trace \
		> $(OBJ_DIR)/build_tb_trace.log 2> $(OBJ_DIR)/build_tb_trace.err \
		|| { echo "verilator build failed:"; cat $(OBJ_DIR)/build_tb_trace.log $(OBJ_DIR)/build_tb_trace.err; exit 1; }
	@if test -s $(OBJ_DIR)/build_tb_trace.err; then echo "verilator warnings:"; cat $(OBJ_DIR)/build_tb_trace.err; fi
	@tail -3 $(OBJ_DIR)/build_tb_trace.log
	@rm -f $(OBJ_DIR)/build_tb_trace.err
	@cd rtl && ../$(OBJ_DIR)/tb_trace

sim-store: $(STORE_RTL) $(STORE_TB) | $(OBJ_DIR)
	@echo "--- verilator: tb_store (segment store) ---"
	@$(VERILATE_STORE) $(STORE_TB) $(STORE_RTL) -o tb_store \
		> $(OBJ_DIR)/build_tb_store.log 2> $(OBJ_DIR)/build_tb_store.err \
		|| { echo "verilator build failed:"; cat $(OBJ_DIR)/build_tb_store.log $(OBJ_DIR)/build_tb_store.err; exit 1; }
	@if test -s $(OBJ_DIR)/build_tb_store.err; then echo "verilator warnings:"; cat $(OBJ_DIR)/build_tb_store.err; fi
	@tail -3 $(OBJ_DIR)/build_tb_store.log
	@rm -f $(OBJ_DIR)/build_tb_store.err
	@./$(OBJ_DIR)/tb_store

sim-compose: $(COMPOSE_RTL) $(COMPOSE_TB) | $(OBJ_DIR)
	@echo "--- verilator: tb_compose (formula mode) ---"
	@$(VERILATE_COMPOSE) $(COMPOSE_TB) $(COMPOSE_RTL) -o tb_compose \
		> $(OBJ_DIR)/build_tb_compose.log 2> $(OBJ_DIR)/build_tb_compose.err \
		|| { echo "verilator build failed:"; cat $(OBJ_DIR)/build_tb_compose.log $(OBJ_DIR)/build_tb_compose.err; exit 1; }
	@if test -s $(OBJ_DIR)/build_tb_compose.err; then echo "verilator warnings:"; cat $(OBJ_DIR)/build_tb_compose.err; fi
	@tail -3 $(OBJ_DIR)/build_tb_compose.log
	@rm -f $(OBJ_DIR)/build_tb_compose.err
	@./$(OBJ_DIR)/tb_compose

sim-compose-golden: golden-export $(COMPOSE_RTL) $(COMPOSE_TB) | $(OBJ_DIR)
	@echo "--- verilator: tb_compose_golden (golden anchors) ---"
	@$(VERILATE_COMPOSE) -DGOLDEN_CHECK $(COMPOSE_TB) $(COMPOSE_RTL) -o tb_compose_golden \
		> $(OBJ_DIR)/build_tb_compose_golden.log 2> $(OBJ_DIR)/build_tb_compose_golden.err \
		|| { echo "verilator build failed:"; cat $(OBJ_DIR)/build_tb_compose_golden.log $(OBJ_DIR)/build_tb_compose_golden.err; exit 1; }
	@if test -s $(OBJ_DIR)/build_tb_compose_golden.err; then echo "verilator warnings:"; cat $(OBJ_DIR)/build_tb_compose_golden.err; fi
	@tail -3 $(OBJ_DIR)/build_tb_compose_golden.log
	@rm -f $(OBJ_DIR)/build_tb_compose_golden.err
	@cd rtl && ../$(OBJ_DIR)/tb_compose_golden

sim-dist: $(DIST_RTL) $(RTL) $(DIST_TB) | $(OBJ_DIR)
	@echo "--- verilator: tb_dist (formula mode) ---"
	@$(VERILATE_DIST) $(DIST_TB) $(DIST_RTL) $(RTL) -o tb_dist \
		> $(OBJ_DIR)/build_tb_dist.log 2> $(OBJ_DIR)/build_tb_dist.err \
		|| { echo "verilator build failed:"; cat $(OBJ_DIR)/build_tb_dist.log $(OBJ_DIR)/build_tb_dist.err; exit 1; }
	@if test -s $(OBJ_DIR)/build_tb_dist.err; then echo "verilator warnings:"; cat $(OBJ_DIR)/build_tb_dist.err; fi
	@tail -3 $(OBJ_DIR)/build_tb_dist.log
	@rm -f $(OBJ_DIR)/build_tb_dist.err
	@./$(OBJ_DIR)/tb_dist

sim-dist-golden: golden-export $(DIST_RTL) $(RTL) $(DIST_TB) | $(OBJ_DIR)
	@echo "--- verilator: tb_dist_golden (golden anchors) ---"
	@$(VERILATE_DIST) -DGOLDEN_CHECK $(DIST_TB) $(DIST_RTL) $(RTL) -o tb_dist_golden \
		> $(OBJ_DIR)/build_tb_dist_golden.log 2> $(OBJ_DIR)/build_tb_dist_golden.err \
		|| { echo "verilator build failed:"; cat $(OBJ_DIR)/build_tb_dist_golden.log $(OBJ_DIR)/build_tb_dist_golden.err; exit 1; }
	@if test -s $(OBJ_DIR)/build_tb_dist_golden.err; then echo "verilator warnings:"; cat $(OBJ_DIR)/build_tb_dist_golden.err; fi
	@tail -3 $(OBJ_DIR)/build_tb_dist_golden.log
	@rm -f $(OBJ_DIR)/build_tb_dist_golden.err
	@cd rtl && ../$(OBJ_DIR)/tb_dist_golden

pnr:
	@NETLIST_ONLY=$(NETLIST_ONLY) bash synth/yosys/run_pnr.sh $(BOARD) $(DESIGN)

# Needs a programmed verify image and the icesprog built from the icesugar
# repository; neither is a build dependency, so this target is not in check.
board-verify:
	@python3 tools/ecp5_pin_verify.py --icesprog $(ICESPROG) $(if $(VERIFY_MHZ),--clock $(VERIFY_MHZ)) $(BOARD_VERIFY_ARGS)

sim-demo: $(DEMO_RTL) $(RTL) $(DEMO_TB) | $(OBJ_DIR)
	@echo "--- verilator: tb_demo (formula mode) ---"
	@$(VERILATE_DEMO) $(DEMO_TB) $(DEMO_RTL) $(RTL) -o tb_demo \
		> $(OBJ_DIR)/build_tb_demo.log 2> $(OBJ_DIR)/build_tb_demo.err \
		|| { echo "verilator build failed:"; cat $(OBJ_DIR)/build_tb_demo.log $(OBJ_DIR)/build_tb_demo.err; exit 1; }
	@if test -s $(OBJ_DIR)/build_tb_demo.err; then echo "verilator warnings:"; cat $(OBJ_DIR)/build_tb_demo.err; fi
	@tail -3 $(OBJ_DIR)/build_tb_demo.log
	@rm -f $(OBJ_DIR)/build_tb_demo.err
	@./$(OBJ_DIR)/tb_demo

# The recovered netlist comes from icebox_vlog. The LP384 recovery is not yet
# simulatable with the current tool, so this channel builds the UP5K.
sim-pnr: $(DEMO_RTL) $(RTL) $(DEMO_TB) | $(OBJ_DIR)
	@$(MAKE) --no-print-directory pnr BOARD=upduino31
	@echo "--- verilator: tb_demo (placed-and-routed bitstream) ---"
	@$(VERILATE_DEMO) -DASC_CHECK $(ASC_LINT) $(ASC) $(DEMO_TB) $(DEMO_RTL) $(RTL) -o tb_demo_asc \
		> $(OBJ_DIR)/build_tb_demo_asc.log 2> $(OBJ_DIR)/build_tb_demo_asc.err \
		|| { echo "verilator build failed:"; cat $(OBJ_DIR)/build_tb_demo_asc.log $(OBJ_DIR)/build_tb_demo_asc.err; exit 1; }
	@if test -s $(OBJ_DIR)/build_tb_demo_asc.err; then echo "verilator warnings:"; cat $(OBJ_DIR)/build_tb_demo_asc.err; fi
	@tail -3 $(OBJ_DIR)/build_tb_demo_asc.log
	@rm -f $(OBJ_DIR)/build_tb_demo_asc.err
	@./$(OBJ_DIR)/tb_demo_asc

# The LP384 bitstream recovery is not simulatable with icebox_vlog yet, so this
# channel runs the placed-and-routed netlist from nextpnr's JSON, one step
# before packing. run_pnr.sh drops the pad cells, which carry no logic.
sim-pnr-lp384: $(DEMO_RTL) $(RTL) $(DEMO_TB) | $(OBJ_DIR)
	@$(MAKE) --no-print-directory pnr BOARD=lp384 NETLIST_ONLY=1
	@echo "--- verilator: tb_demo (placed-and-routed netlist) ---"
	@$(VERILATE_DEMO) -DASC_CHECK $(ASC_LINT) $(PLACED) $(PLACED_CELLS) $(DEMO_TB) $(DEMO_RTL) $(RTL) -o tb_demo_placed \
		> $(OBJ_DIR)/build_tb_demo_placed.log 2> $(OBJ_DIR)/build_tb_demo_placed.err \
		|| { echo "verilator build failed:"; cat $(OBJ_DIR)/build_tb_demo_placed.log $(OBJ_DIR)/build_tb_demo_placed.err; exit 1; }
	@if test -s $(OBJ_DIR)/build_tb_demo_placed.err; then echo "verilator warnings:"; cat $(OBJ_DIR)/build_tb_demo_placed.err; fi
	@tail -3 $(OBJ_DIR)/build_tb_demo_placed.log
	@rm -f $(OBJ_DIR)/build_tb_demo_placed.err
	@./$(OBJ_DIR)/tb_demo_placed

golden-export:
	@echo "--- golden export: tagma_core -> golden_anchors.hex ---"
	@cd ../sw/rust && cargo run --quiet --release -p tagma-core --example golden_export -- ../../hw/rtl/golden_anchors.hex

golden-check:
	python3 tools/check_golden_anchors.py

pad-check:
	python3 -m unittest discover -s tests -p 'test_*.py'

gatesim: golden-export synth | $(OBJ_DIR)
	@echo "--- verilator: tb_gatesim (gate netlist) ---"
	@$(VERILATE) -Wno-UNUSEDSIGNAL -Wno-UNDRIVEN -Wno-TIMESCALEMOD -Wno-DECLFILENAME -DGOLDEN_CHECK synth/yosys/out/tagma_decoder_gates.v $(TB) -o tb_gatesim \
		> $(OBJ_DIR)/build_tb_gatesim.log 2> $(OBJ_DIR)/build_tb_gatesim.err \
		|| { echo "verilator build failed:"; cat $(OBJ_DIR)/build_tb_gatesim.log $(OBJ_DIR)/build_tb_gatesim.err; exit 1; }
	@if test -s $(OBJ_DIR)/build_tb_gatesim.err; then echo "verilator warnings:"; cat $(OBJ_DIR)/build_tb_gatesim.err; fi
	@tail -3 $(OBJ_DIR)/build_tb_gatesim.log
	@rm -f $(OBJ_DIR)/build_tb_gatesim.err
	@cd rtl && ../$(OBJ_DIR)/tb_gatesim

gatesim-compose: golden-export synth | $(OBJ_DIR)
	@echo "--- verilator: tb_compose_gatesim (gate netlist) ---"
	@$(VERILATE_COMPOSE) -Wno-UNUSEDSIGNAL -Wno-UNDRIVEN -Wno-TIMESCALEMOD -Wno-DECLFILENAME -DGOLDEN_CHECK synth/yosys/out/tagma_compose_gates.v $(COMPOSE_TB) -o tb_compose_gatesim \
		> $(OBJ_DIR)/build_tb_compose_gatesim.log 2> $(OBJ_DIR)/build_tb_compose_gatesim.err \
		|| { echo "verilator build failed:"; cat $(OBJ_DIR)/build_tb_compose_gatesim.log $(OBJ_DIR)/build_tb_compose_gatesim.err; exit 1; }
	@if test -s $(OBJ_DIR)/build_tb_compose_gatesim.err; then echo "verilator warnings:"; cat $(OBJ_DIR)/build_tb_compose_gatesim.err; fi
	@tail -3 $(OBJ_DIR)/build_tb_compose_gatesim.log
	@rm -f $(OBJ_DIR)/build_tb_compose_gatesim.err
	@cd rtl && ../$(OBJ_DIR)/tb_compose_gatesim

gatesim-dist: golden-export synth | $(OBJ_DIR)
	@echo "--- verilator: tb_dist_gatesim (gate netlist) ---"
	@$(VERILATE_DIST) -Wno-UNUSEDSIGNAL -Wno-UNDRIVEN -Wno-TIMESCALEMOD -Wno-DECLFILENAME -DGOLDEN_CHECK synth/yosys/out/tagma_dist_gates.v $(DIST_TB) -o tb_dist_gatesim \
		> $(OBJ_DIR)/build_tb_dist_gatesim.log 2> $(OBJ_DIR)/build_tb_dist_gatesim.err \
		|| { echo "verilator build failed:"; cat $(OBJ_DIR)/build_tb_dist_gatesim.log $(OBJ_DIR)/build_tb_dist_gatesim.err; exit 1; }
	@if test -s $(OBJ_DIR)/build_tb_dist_gatesim.err; then echo "verilator warnings:"; cat $(OBJ_DIR)/build_tb_dist_gatesim.err; fi
	@tail -3 $(OBJ_DIR)/build_tb_dist_gatesim.log
	@rm -f $(OBJ_DIR)/build_tb_dist_gatesim.err
	@cd rtl && ../$(OBJ_DIR)/tb_dist_gatesim

equiv: synth
	cd synth/yosys && yosys -q -s equiv.ys
	cd synth/yosys && yosys -q -s equiv_compose.ys
	cd synth/yosys && yosys -q -s equiv_dist.ys
	@echo "equiv: RTL and gate netlists are formally equivalent"

synth:
	cd synth/yosys && bash run.sh

report: synth
	@echo "=== gate-level estimate (decoder) ==="
	@cat synth/yosys/reports/gates_stat.txt
	@echo "=== gate-level estimate (compose) ==="
	@cat synth/yosys/reports/compose_gates_stat.txt
	@echo "=== gate-level estimate (distance) ==="
	@cat synth/yosys/reports/dist_gates_stat.txt
	@echo "=== iCE40 ==="
	@cat synth/yosys/reports/ice40_stat.txt

VISUALS_GDS ?= openroad/results/tagma_demo/base/6_final.gds
VISUALS_OUT ?= visuals/out
# The die, a close crop of the dense centre, and the routing with the power straps withheld.
# The die at its full frame is the page's 3D view, so the stills cover only what the stack does not.
VISUALS_DETAIL_CROP ?= 50,24,102,76
VISUALS_ROUTING_CROP ?= 0,0,119.49,119.49
VISUALS_TILE_CROP ?= 30,25,115,72.81
# The plates of the 3D view: the whole square die, square, transparent so they stack.
VISUALS_STACK_CROP ?= 50,30,110,90
VISUALS_STACK_SIZE ?= 1200
VISUALS_STACK_LAYERS ?= 67 68 69 70 71 72
VISUALS_RUN = uv run --python 3.11 --with gdstk --with matplotlib python visuals/render_gds.py

visuals:
	$(VISUALS_RUN) --gds $(VISUALS_GDS) --out $(VISUALS_OUT) --name silicon-detail \
		--crop $(VISUALS_DETAIL_CROP) --size 1800
	$(VISUALS_RUN) --gds $(VISUALS_GDS) --out $(VISUALS_OUT) --name silicon-routing \
		--crop $(VISUALS_ROUTING_CROP) --size 1600 --layers 67,68,69,70
	$(VISUALS_RUN) --gds $(VISUALS_GDS) --out $(VISUALS_OUT) --name silicon-tile \
		--crop $(VISUALS_TILE_CROP) --size 1600

visuals-stack:
	@for layer in $(VISUALS_STACK_LAYERS); do \
		$(VISUALS_RUN) --gds $(VISUALS_GDS) --out $(VISUALS_OUT)/stack --name layer-$$layer \
			--crop $(VISUALS_STACK_CROP) --size $(VISUALS_STACK_SIZE) --layers $$layer --background none || exit 1; \
	done

# The print figures: monochrome vector, the whole die, for the documentation in the SSCCS corpus.
# The per-layer union leaves the shapes unchanged and keeps each file small enough to embed.
visuals-print:
	$(VISUALS_RUN) --gds $(VISUALS_GDS) --out $(VISUALS_OUT)/print --name gds-die \
		--crop die --size 2400 --layers 68,69,70,71,72 --palette mono --merge --frame --svg
	$(VISUALS_RUN) --gds $(VISUALS_GDS) --out $(VISUALS_OUT)/print --name gds-routing \
		--crop die --size 2400 --layers 68,69,70 --palette mono --merge --frame --svg

# The targets share obj_dir and synth/yosys/out, so a parallel make would race
# on files they all write. Enforce serial execution.
.NOTPARALLEL:

# The list is serial for the same reason.
check: sim sim-golden sim-pipe sim-anchor sim-store sim-compose sim-compose-golden sim-dist sim-dist-golden sim-demo pad-check sim-pnr sim-pnr-lp384 golden-check gatesim gatesim-compose gatesim-dist equiv synth

coverage: check coverage-summary

# The summary on its own, for a caller that has already run check. The gate and
# the summary used to be one target, so an image build that ran check and then
# coverage paid for every simulation twice to print these lines.
coverage-summary:
	@echo "coverage: 11,172 / 11,172 valid code points in 3 channels (formula, golden, netlist) + 2^16 inputs in formal equivalence"
	@echo "coverage: the valid input space is exhaustively covered; invalid states are structurally detectable by design"
	@echo "coverage: 11,172 / 11,172 segment store slots read back, reserved addresses read zero"
	@echo "coverage: compose over all 32,768 axis combinations plus the 11,172 golden pairs, netlist re-verified at gate level"
	@echo "coverage: distance over 11,172 code points against two references and a varying-operand sweep, plus the golden decomposition, netlist re-verified at gate level"
	@echo "coverage: the demo top agrees with the UP5K bitstream and the LP384 placed netlist over all 65,536 code points each"

clean:
	rm -rf $(OBJ_DIR) synth/yosys/out $(GOLDEN) rtl/trace.vcd rtl/trace_demo.vcd
	rm -f synth/yosys/reports/*.log synth/yosys/reports/*/*.log
