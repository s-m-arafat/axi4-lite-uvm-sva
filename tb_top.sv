module tb_top;
  import uvm_pkg::*;
  import axil_pkg::*;

  logic       clk = 0;
  logic       rst_n = 1;
  logic [2:0] stall = 0;

  always #5 clk = ~clk;

  // Start high and then drop. "negedge rst_n" in the slave needs a falling edge,
  // and a signal that is 0 from the start never falls.
  initial begin
    #1  rst_n = 0;
    #41 rst_n = 1;
  end

  // Random back-pressure: each READY is held low about half of the time.
  always @(posedge clk) stall <= 3'($urandom);

  axil_if bus (clk, rst_n);

  axil_slave dut (
    .clk, .rst_n, .stall,
    .awvalid(bus.awvalid), .awready(bus.awready), .awaddr(bus.awaddr),
    .wvalid(bus.wvalid), .wready(bus.wready), .wdata(bus.wdata), .wstrb(bus.wstrb),
    .bvalid(bus.bvalid), .bready(bus.bready), .bresp(bus.bresp),
    .arvalid(bus.arvalid), .arready(bus.arready), .araddr(bus.araddr),
    .rvalid(bus.rvalid), .rready(bus.rready), .rdata(bus.rdata), .rresp(bus.rresp)
  );

  axil_sva chk (
    .clk, .rst_n,
    .awvalid(bus.awvalid), .awready(bus.awready), .awaddr(bus.awaddr),
    .wvalid(bus.wvalid), .wready(bus.wready), .wdata(bus.wdata), .wstrb(bus.wstrb),
    .bvalid(bus.bvalid), .bready(bus.bready), .bresp(bus.bresp),
    .arvalid(bus.arvalid), .arready(bus.arready), .araddr(bus.araddr),
    .rvalid(bus.rvalid), .rready(bus.rready), .rdata(bus.rdata), .rresp(bus.rresp)
  );

  initial begin
    // Classes cannot see module signals, so hand them the interface here.
    uvm_config_db#(virtual axil_if)::set(null, "*", "vif", bus);
    run_test();  // the test name comes from +UVM_TESTNAME
  end
endmodule
