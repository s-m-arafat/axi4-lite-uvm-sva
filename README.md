# AXI4-Lite slave: UVM testbench with SVA checks

Study project. The first version was written with Claude (AI); I am working through it line by line and rewriting it.

A small AXI4-Lite slave (16 registers of 32 bits), a UVM testbench that sends random reads and writes to it, and a separate module of protocol assertions.

## Files (a good reading order)
- `axil_slave.sv` - the design. Byte strobes, SLVERR for 0x40-0xFF, AW and W in any order.
- `axil_if.sv` - the bus wires.
- `axil_sva.sv` - the protocol assertions.
- `sva_test.sv` - breaks each rule on purpose to prove the assertion fires. No UVM.
- `axil_pkg.sv` - UVM classes: item, sequence, driver, monitor, scoreboard, coverage, env, tests.
- `tb_top.sv` - clock, reset, random READY stalls, connections.

## Run
Needs Verilator, Icarus Verilog and the UVM source. The UVM build takes one to two minutes and each UVM run 10 to 25 seconds.

    make sva_test                            # test the assertions, quick
    make test                                # both UVM tests, 3 seeds each
    make run TEST=axil_error_test SEED=7     # one run
    make run DUT=/path/to/broken_slave.sv    # try a slave with a bug in it
    make test UVM_HOME=/path/to/uvm/src      # other UVM location

## What the WSTRB check does
AXI4-Lite allows every WSTRB pattern, including 0000, so no pattern is illegal. The checks are only: WSTRB is not X while WVALID is high, and it does not change while waiting for WREADY.

## Results (Verilator 5.055, Icarus 14.0 devel)
- `make lint`: no warnings.
- `make sva_test`: correct traffic fires nothing. All 17 assertions fired on their planted mistake: 16 in Verilator, `a_wstrb_known` in Icarus because Verilator has no X.
- `make test`: `axil_rand_test` and `axil_error_test` passed with seeds 1, 2 and 3, 1016 transactions checked in each run, 0 UVM_ERROR.
- Functional coverage: 83.3% for each `axil_rand_test` run (it never makes an error response, so those bins stay empty), 100.0% for each `axil_error_test` run. This is only the small covergroup in `axil_pkg.sv`.
- 15 bugs were put into copies of the slave, one at a time. 14 were caught:
  - by the scoreboard: strobes ignored; OKAY instead of SLVERR; bad address overwrites a register; address 0x40 accepted as valid; SLVERR never goes back to OKAY; registers missing from the reset; write uses the live address, data or strobe wires instead of the stored copy (3 bugs)
  - by an assertion: BVALID before W, BVALID dropped early, RVALID dropped early, RDATA changes while waiting
  - by the UVM timeout: BVALID never comes
- 1 bug was NOT caught: a read that returns old data while a write response is waiting. The driver never overlaps a read with a write, so this cannot show up.
- The three "live wires" bugs and the missing reset passed in the first version of the testbench. They are the reason for the random junk in the driver and for `+verilator+rand+reset+2` in the Makefile.

Each run prints 25 UVM warnings about component names. They come from building UVM without its C code (`UVM_NO_DPI`).

## Limits / not done
- Comparison against the Vivado AXI VIP has NOT been done.
- One transaction at a time. No overlapping reads and writes, no second request before the first is answered.
- Reset is applied only once, at the start. No reset in the middle of traffic.
- The slave has an extra `stall` input so the testbench can delay READY. Tie it to 0 in real use.
- AWPROT and ARPROT are left out.
- `a_wstrb_known` can never fire in the Verilator UVM runs, only in Icarus.
- Not synthesized, and not run on any other simulator.

## How to compare with the Vivado AXI VIP
These steps are a plan. They have not been tried.
1. In Vivado, add "AXI Verification IP" from the IP catalog: protocol AXI4LITE, mode Master, 8-bit address, 32-bit data.
2. Write a small testbench that connects the VIP to `axil_slave` (`stall` = 0) and also to `axil_sva`. Leave the VIP's PROT outputs open.
3. In it, import the VIP packages, create the VIP's master agent, call `start_master()`, and send the same kinds of writes and reads, including addresses above 0x3F.
4. Break the slave (for example, drop BVALID early) and note whether the VIP's built-in checker and `axil_sva` both report it.
5. Write down every difference here, with the Vivado version used.
