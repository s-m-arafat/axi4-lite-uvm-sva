// All AXI4-Lite wires in one bundle, so the UVM classes need only one handle.
// AWPROT and ARPROT are left out because this slave does not use them.
interface axil_if (input logic clk, input logic rst_n);
  logic        awvalid, awready;
  logic [7:0]  awaddr;

  logic        wvalid, wready;
  logic [31:0] wdata;
  logic [3:0]  wstrb;

  logic        bvalid, bready;
  logic [1:0]  bresp;

  logic        arvalid, arready;
  logic [7:0]  araddr;

  logic        rvalid, rready;
  logic [31:0] rdata;
  logic [1:0]  rresp;
endinterface
