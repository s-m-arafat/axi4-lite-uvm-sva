// AXI4-Lite protocol checks. This module only watches the bus.
// Every name starting with a_ is tested by sva_test.sv, which breaks that rule
// on purpose and expects this checker to complain.
module axil_sva (
  input logic        clk, rst_n,
  input logic        awvalid, awready,
  input logic [7:0]  awaddr,
  input logic        wvalid, wready,
  input logic [31:0] wdata,
  input logic [3:0]  wstrb,
  input logic        bvalid, bready,
  input logic [1:0]  bresp,
  input logic        arvalid, arready,
  input logic [7:0]  araddr,
  input logic        rvalid, rready,
  input logic [31:0] rdata,
  input logic [1:0]  rresp
);

// Icarus Verilog cannot read concurrent assertions. It is only used to test
// check 5 at the bottom, so everything else is hidden from it.
`ifndef __ICARUS__

  // Saves repeating the clock and reset in every assertion.
  default clocking @(posedge clk); endclocking
  default disable iff (!rst_n);

  // 1. Once VALID is high it must stay high until READY is seen.
  //    |=> means "then, on the next clock".
  a_aw_valid_held: assert property (awvalid && !awready |=> awvalid);
  a_w_valid_held:  assert property (wvalid  && !wready  |=> wvalid);
  a_b_valid_held:  assert property (bvalid  && !bready  |=> bvalid);
  a_ar_valid_held: assert property (arvalid && !arready |=> arvalid);
  a_r_valid_held:  assert property (rvalid  && !rready  |=> rvalid);

  // 2. The payload must not change while VALID is waiting for READY.
  a_aw_stable:    assert property (awvalid && !awready |=> $stable(awaddr));
  a_w_stable:     assert property (wvalid  && !wready  |=> $stable(wdata));
  a_wstrb_stable: assert property (wvalid  && !wready  |=> $stable(wstrb));
  a_b_stable:     assert property (bvalid  && !bready  |=> $stable(bresp));
  a_ar_stable:    assert property (arvalid && !arready |=> $stable(araddr));
  a_r_stable:     assert property (rvalid  && !rready  |=> $stable({rdata, rresp}));

  // 3. A response needs a request first. Count accepted requests that have not
  //    been answered yet.
  // shortcut: 4-bit counters, make them wider for more than 15 open requests
  logic [3:0] aw_open, w_open, ar_open;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      aw_open <= '0;
      w_open  <= '0;
      ar_open <= '0;
    end else begin
      aw_open <= aw_open + 4'(awvalid && awready) - 4'(bvalid && bready);
      w_open  <= w_open  + 4'(wvalid  && wready)  - 4'(bvalid && bready);
      ar_open <= ar_open + 4'(arvalid && arready) - 4'(rvalid && rready);
    end
  end

  // A response in the same cycle as the request also fails here. That is
  // correct: AXI does not allow a combinational path from input to output.
  a_b_after_aw: assert property (bvalid |-> aw_open != 0);
  a_b_after_w:  assert property (bvalid |-> w_open  != 0);
  a_r_after_ar: assert property (rvalid |-> ar_open != 0);

  // 4. No VALID during reset. "disable iff (1'b0)" replaces the default,
  //    which would switch these checks off exactly when they are needed.
  a_master_quiet_in_reset: assert property (disable iff (1'b0)
    !rst_n |-> !awvalid && !wvalid && !arvalid);
  a_slave_quiet_in_reset: assert property (disable iff (1'b0)
    !rst_n |-> !bvalid && !rvalid);

  // An assertion about waiting proves nothing if nobody ever waits, so count
  // the waiting cycles and print them at the end.
  int aw_waits, w_waits, b_waits, ar_waits, r_waits;
  c_aw_wait: cover property (awvalid && !awready) aw_waits++;
  c_w_wait:  cover property (wvalid  && !wready)  w_waits++;
  c_b_wait:  cover property (bvalid  && !bready)  b_waits++;
  c_ar_wait: cover property (arvalid && !arready) ar_waits++;
  c_r_wait:  cover property (rvalid  && !rready)  r_waits++;

  final $display("SVA wait cycles seen: AW=%0d W=%0d B=%0d AR=%0d R=%0d",
                 aw_waits, w_waits, b_waits, ar_waits, r_waits);

`endif

  // 5. AXI4-Lite allows every WSTRB pattern, even 4'b0000, so there is no
  //    illegal value to look for. We only check that it is not X (here) and
  //    that it does not change while waiting (a_wstrb_stable above).
  //    There is no X in Verilator, so this one can only fire in a simulator
  //    that has X. It is a plain (immediate) assertion so that Icarus can run it.
  always @(posedge clk)
    if (rst_n && wvalid)
      a_wstrb_known: assert (!$isunknown(wstrb));

endmodule
