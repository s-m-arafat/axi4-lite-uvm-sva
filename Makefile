# Folder that contains uvm_pkg.sv. Override: make test UVM_HOME=/path/to/uvm/src
UVM_HOME ?= ../../tools/uvm/src

TEST ?= axil_rand_test
SEED ?= 1
# Point this at a broken copy of the slave to see the testbench catch it.
DUT  ?= axil_slave.sv

# Each slave file gets its own build folder, so builds never mix. The name uses
# the whole path (with / turned into _), because a broken copy in another folder
# may also be called axil_slave.sv.
OBJ     = obj_$(subst /,_,$(basename $(DUT)))
SIM     = $(OBJ)/sim
SVA_SIM = obj_sva/sim

# Every assertion name in the checker except a_wstrb_known, which needs X values
# and is tested with Icarus instead.
ASSERTS = $(filter-out a_wstrb_known,$(shell grep -oE '^ *a_[a-z_]+' axil_sva.sv))

.PHONY: all test run sva_test lint clean

all: lint sva_test test

# Both tests with three seeds each. Stops at the first failure.
test: $(SIM)
	@for t in axil_rand_test axil_error_test; do for s in 1 2 3; do \
	  $(MAKE) --no-print-directory run TEST=$$t SEED=$$s || exit 1; \
	done; done

# UVM exits with 0 even after a UVM_ERROR, so the log must be checked too.
# rand+reset+2 starts every flip-flop with a random value. Verilator has no X, so
# without this a register that is missing from the reset would just read as 0.
run: $(SIM)
	@$(SIM) +UVM_TESTNAME=$(TEST) +verilator+seed+$(SEED) +verilator+rand+reset+2 > $(TEST)_$(SEED).log 2>&1 \
	  && grep -Eq '^UVM_ERROR : +0$$' $(TEST)_$(SEED).log \
	  && grep -Eq '^UVM_FATAL : +0$$' $(TEST)_$(SEED).log \
	  || { grep -E 'UVM_ERROR|UVM_FATAL|%Error' $(TEST)_$(SEED).log | head; \
	       echo "FAIL $(TEST) seed $(SEED), see $(TEST)_$(SEED).log"; exit 1; }
	@grep -hE 'transactions checked|functional coverage|SVA wait' $(TEST)_$(SEED).log
	@echo "PASS $(TEST) seed $(SEED)"

$(SIM): $(DUT) axil_if.sv axil_sva.sv axil_pkg.sv tb_top.sv
	verilator --binary -j 3 --timing --assert --coverage \
	  -Wno-fatal -Wno-lint -Wno-style +define+UVM_NO_DPI \
	  +incdir+$(UVM_HOME) $(UVM_HOME)/uvm_pkg.sv $^ \
	  --timescale 1ns/1ps --top-module tb_top -CFLAGS -O0 --Mdir $(OBJ) -o sim

# Correct traffic must pass. Then each planted mistake must be reported by the
# assertion with the same name.
sva_test: $(SVA_SIM)
	@$(SVA_SIM) +bug=none > sva_none.log 2>&1 || { cat sva_none.log; exit 1; }
	@echo "ok: correct traffic, nothing fired"
	@for a in $(ASSERTS); do \
	  if $(SVA_SIM) +bug=$$a > sva_$$a.log 2>&1; then echo "FAIL $$a did not fire"; exit 1; fi; \
	  grep -q "Assertion failed in .*$$a" sva_$$a.log || { echo "FAIL $$a"; cat sva_$$a.log; exit 1; }; \
	  echo "ok: $$a fired"; \
	done
	@iverilog -g2012 -o sva_x.vvp axil_sva.sv sva_test.sv
	@vvp sva_x.vvp +bug=none > sva_x_none.log
	@! grep -q ERROR sva_x_none.log || { echo "FAIL icarus, correct traffic"; exit 1; }
	@vvp sva_x.vvp +bug=a_wstrb_known > sva_x.log; \
	  grep -q "ERROR: axil_sva.sv" sva_x.log || { echo "FAIL a_wstrb_known"; exit 1; }
	@echo "ok: a_wstrb_known fired (Icarus)"

$(SVA_SIM): axil_sva.sv sva_test.sv
	verilator --binary -j 3 --timing --assert --coverage -Wno-fatal $^ \
	  --top-module sva_test --Mdir obj_sva -o sim

lint:
	verilator --lint-only -Wall $(DUT)

clean:
	rm -rf obj_* *.log *.vvp *.dat *.vcd
