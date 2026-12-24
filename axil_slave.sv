// AXI4-Lite slave with 16 registers of 32 bits.
// Addresses 0x00-0x3F are valid. 0x40-0xFF answer with SLVERR.
module axil_slave (
  input  logic        clk,
  input  logic        rst_n,

  // Test hook: a 1 holds the matching READY low. Tie to 0 in a real design.
  // stall[0] = AW, stall[1] = W, stall[2] = AR
  input  logic [2:0]  stall,

  input  logic        awvalid,
  output logic        awready,
  input  logic [7:0]  awaddr,

  input  logic        wvalid,
  output logic        wready,
  input  logic [31:0] wdata,
  input  logic [3:0]  wstrb,

  output logic        bvalid,
  input  logic        bready,
  output logic [1:0]  bresp,

  input  logic        arvalid,
  output logic        arready,
  input  logic [7:0]  araddr,

  output logic        rvalid,
  input  logic        rready,
  output logic [31:0] rdata,
  output logic [1:0]  rresp
);

  localparam logic [1:0] OKAY   = 2'b00;
  localparam logic [1:0] SLVERR = 2'b10;

  logic [31:0] regs [16];

  // ---- Write side ----
  // AW and W are separate channels and may arrive in any order, so each one is
  // stored on its own. The write happens when both have been stored.
  logic        aw_held, w_held;
  logic [7:0]  awaddr_q;
  logic [31:0] wdata_q;
  logic [3:0]  wstrb_q;

  // Not ready while a response is waiting, so only one write is open at a time.
  assign awready = !aw_held && !bvalid && !stall[0];
  assign wready  = !w_held  && !bvalid && !stall[1];

  // Asynchronous reset: BVALID must be low during reset even before the first
  // clock edge.
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      aw_held  <= 1'b0;
      w_held   <= 1'b0;
      awaddr_q <= '0;
      wdata_q  <= '0;
      wstrb_q  <= '0;
      bvalid   <= 1'b0;
      bresp    <= OKAY;
      for (int i = 0; i < 16; i++) regs[i] <= '0;
    end else begin
      if (awvalid && awready) begin
        aw_held  <= 1'b1;
        awaddr_q <= awaddr;
      end

      if (wvalid && wready) begin
        w_held  <= 1'b1;
        wdata_q <= wdata;
        wstrb_q <= wstrb;
      end

      if (aw_held && w_held) begin
        aw_held <= 1'b0;
        w_held  <= 1'b0;
        bvalid  <= 1'b1;
        if (awaddr_q < 8'h40) begin
          bresp <= OKAY;
          // Bits [1:0] are ignored: every register is a whole 4-byte word.
          for (int i = 0; i < 4; i++)
            if (wstrb_q[i]) regs[awaddr_q[5:2]][8*i +: 8] <= wdata_q[8*i +: 8];
        end else begin
          bresp <= SLVERR;
        end
      end

      if (bvalid && bready) bvalid <= 1'b0;
    end
  end

  // ---- Read side ----
  assign arready = !rvalid && !stall[2];

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      rvalid <= 1'b0;
      rdata  <= '0;
      rresp  <= OKAY;
    end else begin
      if (arvalid && arready) begin
        rvalid <= 1'b1;
        if (araddr < 8'h40) begin
          rdata <= regs[araddr[5:2]];
          rresp <= OKAY;
        end else begin
          rdata <= '0;
          rresp <= SLVERR;
        end
      end

      if (rvalid && rready) rvalid <= 1'b0;
    end
  end

endmodule
