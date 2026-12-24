// Tests the checker itself. There is no slave here: this file drives both sides
// of the bus by hand, first correctly, then with one planted mistake.
//   +bug=none            only correct traffic, no assertion may fire
//   +bug=a_aw_stable     break that rule, that assertion must fire
module sva_test;
  logic        clk = 0, rst_n = 0;
  logic        awvalid = 0, awready = 0, wvalid = 0, wready = 0;
  logic        bvalid = 0, bready = 0, arvalid = 0, arready = 0;
  logic        rvalid = 0, rready = 0;
  logic [7:0]  awaddr = 0, araddr = 0;
  logic [31:0] wdata = 0, rdata = 0;
  logic [3:0]  wstrb = 0;
  logic [1:0]  bresp = 0, rresp = 0;
  string       bug;

  always #5 clk = ~clk;

  axil_sva chk (.*);

  // Signals change with <= after the clock edge, like flip-flop outputs, so the
  // checker always samples the old value at the edge.
  task tick; @(posedge clk); endtask

  // One legal write (W before AW) and one legal read, with waiting on every
  // channel.
  task good_traffic;
    wvalid <= 1; wdata <= 32'h1234; wstrb <= 4'b0011; tick; tick;
    wready <= 1; tick;
    wvalid <= 0; wready <= 0;
    awvalid <= 1; awaddr <= 8'h10; tick; tick;
    awready <= 1; tick;
    awvalid <= 0; awready <= 0;
    bvalid <= 1; bresp <= 2'b10; tick; tick;
    bready <= 1; tick;
    bvalid <= 0; bready <= 0;
    arvalid <= 1; araddr <= 8'h10; tick; tick;
    arready <= 1; tick;
    arvalid <= 0; arready <= 0;
    rvalid <= 1; rdata <= 32'h1234; tick; tick;
    rready <= 1; tick;
    rvalid <= 0; rready <= 0; tick; tick;
  endtask

  // Complete only the address or only the data half of a write.
  task aw_only; awvalid <= 1; awready <= 1; tick; awvalid <= 0; awready <= 0; endtask
  task w_only;  wvalid  <= 1; wready  <= 1; tick; wvalid  <= 0; wready  <= 0; endtask
  task ar_only; arvalid <= 1; arready <= 1; tick; arvalid <= 0; arready <= 0; endtask

  initial begin
    if (!$value$plusargs("bug=%s", bug)) bug = "none";
    tick; tick;
    rst_n <= 1; tick;
    good_traffic;

    case (bug)
      "none": ;

      // VALID dropped before READY
      "a_aw_valid_held": begin awvalid <= 1; tick; awvalid <= 0; end
      "a_w_valid_held":  begin wvalid  <= 1; tick; wvalid  <= 0; end
      "a_ar_valid_held": begin arvalid <= 1; tick; arvalid <= 0; end
      "a_b_valid_held":  begin aw_only; w_only; bvalid <= 1; tick; bvalid <= 0; end
      "a_r_valid_held":  begin ar_only; rvalid <= 1; tick; rvalid <= 0; end

      // payload changed while waiting
      "a_aw_stable":     begin awvalid <= 1; tick; awaddr <= ~awaddr; end
      "a_w_stable":      begin wvalid  <= 1; tick; wdata  <= ~wdata; end
      "a_wstrb_stable":  begin wvalid  <= 1; tick; wstrb  <= ~wstrb; end
      "a_ar_stable":     begin arvalid <= 1; tick; araddr <= ~araddr; end
      "a_b_stable":      begin aw_only; w_only; bvalid <= 1; tick; bresp <= ~bresp; end
      "a_r_stable":      begin ar_only; rvalid <= 1; tick; rdata <= ~rdata; end

      // response without its request
      "a_b_after_aw":    begin w_only;  bvalid <= 1; end
      "a_b_after_w":     begin aw_only; bvalid <= 1; end
      "a_r_after_ar":    begin rvalid <= 1; end

      // VALID during reset
      "a_master_quiet_in_reset": begin rst_n <= 0; awvalid <= 1; end
      "a_slave_quiet_in_reset":  begin rst_n <= 0; rvalid  <= 1; end

      "a_wstrb_known":   begin wvalid <= 1; wstrb <= 4'b00x1; end

      default: $fatal(1, "no planted mistake written for %s", bug);
    endcase

    tick; tick; tick;
    $display("sva_test finished, bug=%s", bug);
    $finish;
  end
endmodule
