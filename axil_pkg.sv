package axil_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  localparam bit [1:0] OKAY   = 2'b00;
  localparam bit [1:0] SLVERR = 2'b10;

  // ---------------------------------------------------------------- item
  // One read or one write.
  class axil_item extends uvm_sequence_item;
    rand bit        is_write;
    rand bit [7:0]  addr;
    rand bit [31:0] data;        // write data, or the data that was read
    rand bit [3:0]  strb;
    bit [1:0]       resp;

    // Clock cycles to wait before raising AWVALID/ARVALID, WVALID, BREADY/RREADY.
    rand int addr_delay;
    rand int data_delay;
    rand int resp_delay;

    // Filled in by the monitor: the cycle in which AW and W were accepted.
    int aw_cycle;
    int w_cycle;

    constraint c_addr  { addr < 8'h40; }
    constraint c_strb  { strb dist {4'hF := 5, [4'h0:4'hE] :/ 5}; }
    constraint c_delay {
      addr_delay inside {[0:4]};
      data_delay inside {[0:4]};
      resp_delay inside {[0:12]};
    }

    `uvm_object_utils(axil_item)

    function new(string name = "axil_item");
      super.new(name);
    endfunction

    function string convert2string();
      return $sformatf("%s addr=%02h data=%08h strb=%04b resp=%02b",
                       is_write ? "WRITE" : "READ ", addr, data, strb, resp);
    endfunction
  endclass

  // Used by the error test. A constraint with the same name replaces the one in
  // the parent class.
  class axil_err_item extends axil_item;
    constraint c_addr { addr dist {[8'h00:8'h3F] :/ 1, [8'h40:8'hFF] :/ 1}; }
    constraint c_strb { strb dist {4'hF := 1, [4'h0:4'hE] :/ 9}; }

    `uvm_object_utils(axil_err_item)

    function new(string name = "axil_err_item");
      super.new(name);
    endfunction
  endclass

  // ---------------------------------------------------------------- sequence
  class axil_seq extends uvm_sequence #(axil_item);
    int n_random = 1000;

    `uvm_object_utils(axil_seq)

    function new(string name = "axil_seq");
      super.new(name);
    endfunction

    task body();
      repeat (n_random) begin
        // create() goes through the factory, so the error test can swap the type.
        req = axil_item::type_id::create("req");
        start_item(req);
        if (!req.randomize()) `uvm_fatal("SEQ", "randomize failed")
        finish_item(req);
      end

      // Read every register once, so a wrong write cannot stay hidden just
      // because no random read came after it.
      for (int i = 0; i < 16; i++) begin
        req = axil_item::type_id::create("req");
        start_item(req);
        if (!req.randomize() with { is_write == 0; addr == 8'(i * 4); })
          `uvm_fatal("SEQ", "randomize failed")
        finish_item(req);
      end
    endtask
  endclass

  // ---------------------------------------------------------------- driver
  // Acts as the AXI master, one transaction at a time.
  class axil_driver extends uvm_driver #(axil_item);
    virtual axil_if vif;

    `uvm_component_utils(axil_driver)

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
      if (!uvm_config_db#(virtual axil_if)::get(this, "", "vif", vif))
        `uvm_fatal("DRV", "no virtual interface")
    endfunction

    task run_phase(uvm_phase phase);
      vif.awvalid <= 0;
      vif.wvalid  <= 0;
      vif.bready  <= 0;
      vif.arvalid <= 0;
      vif.rready  <= 0;
      @(posedge vif.rst_n);  // the end of reset
      @(posedge vif.clk);

      forever begin
        seq_item_port.get_next_item(req);
        if (req.is_write) drive_write();
        else              drive_read();
        seq_item_port.item_done();
      end
    endtask

    // The three channels run in parallel. The random delays then decide whether
    // AW or W goes first, and whether BREADY comes before or after BVALID.
    // When VALID drops, the payload becomes random junk. A slave that forgot to
    // store the value at the handshake then uses the junk and gets caught.
    task drive_write();
      fork
        begin
          repeat (req.addr_delay) @(posedge vif.clk);
          vif.awvalid <= 1;
          vif.awaddr  <= req.addr;
          do @(posedge vif.clk); while (!vif.awready);
          vif.awvalid <= 0;
          vif.awaddr  <= 8'($urandom);
        end
        begin
          repeat (req.data_delay) @(posedge vif.clk);
          vif.wvalid <= 1;
          vif.wdata  <= req.data;
          vif.wstrb  <= req.strb;
          do @(posedge vif.clk); while (!vif.wready);
          vif.wvalid <= 0;
          vif.wdata  <= $urandom;
          vif.wstrb  <= 4'($urandom);
        end
        begin
          repeat (req.resp_delay) @(posedge vif.clk);
          vif.bready <= 1;
          do @(posedge vif.clk); while (!vif.bvalid);
          vif.bready <= 0;
        end
      join
    endtask

    task drive_read();
      fork
        begin
          repeat (req.addr_delay) @(posedge vif.clk);
          vif.arvalid <= 1;
          vif.araddr  <= req.addr;
          do @(posedge vif.clk); while (!vif.arready);
          vif.arvalid <= 0;
          vif.araddr  <= 8'($urandom);
        end
        begin
          repeat (req.resp_delay) @(posedge vif.clk);
          vif.rready <= 1;
          do @(posedge vif.clk); while (!vif.rvalid);
          vif.rready <= 0;
        end
      join
    endtask
  endclass

  // ---------------------------------------------------------------- monitor
  // Rebuilds transactions from the wires only. It never talks to the driver.
  // shortcut: holds one write and one read, use queues if the driver ever
  // sends a new request before the last one was answered
  class axil_monitor extends uvm_monitor;
    virtual axil_if vif;
    uvm_analysis_port #(axil_item) ap;

    `uvm_component_utils(axil_monitor)

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
      ap = new("ap", this);
      if (!uvm_config_db#(virtual axil_if)::get(this, "", "vif", vif))
        `uvm_fatal("MON", "no virtual interface")
    endfunction

    task run_phase(uvm_phase phase);
      int       cycle = 0;
      axil_item wr = axil_item::type_id::create("wr");
      axil_item rd = axil_item::type_id::create("rd");
      wr.is_write = 1;

      forever begin
        @(posedge vif.clk);
        cycle++;
        if (vif.awvalid && vif.awready) begin
          wr.addr     = vif.awaddr;
          wr.aw_cycle = cycle;
        end
        if (vif.wvalid && vif.wready) begin
          wr.data    = vif.wdata;
          wr.strb    = vif.wstrb;
          wr.w_cycle = cycle;
        end
        if (vif.bvalid && vif.bready) begin
          wr.resp = vif.bresp;
          ap.write(wr);
          // A new object, because the receivers may still hold the old one.
          wr = axil_item::type_id::create("wr");
          wr.is_write = 1;
        end
        if (vif.arvalid && vif.arready) rd.addr = vif.araddr;
        if (vif.rvalid && vif.rready) begin
          rd.data = vif.rdata;
          rd.resp = vif.rresp;
          ap.write(rd);
          rd = axil_item::type_id::create("rd");
        end
      end
    endtask
  endclass

  // ---------------------------------------------------------------- scoreboard
  // Keeps its own copy of the registers and compares every answer with it.
  class axil_scoreboard extends uvm_subscriber #(axil_item);
    bit [31:0] model [16];
    int        n_checked;

    `uvm_component_utils(axil_scoreboard)

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    function void write(axil_item t);
      bit        in_range = (t.addr < 8'h40);
      bit [1:0]  exp_resp = in_range ? OKAY : SLVERR;
      bit [31:0] exp_data = in_range ? model[t.addr[5:2]] : 32'h0;

      n_checked++;
      `uvm_info("SCB", t.convert2string(), UVM_HIGH)

      if (t.resp != exp_resp)
        `uvm_error("SCB", $sformatf("%s, expected resp=%02b", t.convert2string(), exp_resp))

      if (!t.is_write && t.data != exp_data)
        `uvm_error("SCB", $sformatf("%s, expected data=%08h", t.convert2string(), exp_data))

      if (t.is_write && in_range)
        for (int i = 0; i < 4; i++)
          if (t.strb[i]) model[t.addr[5:2]][8*i +: 8] = t.data[8*i +: 8];
    endfunction
  endclass

  // ---------------------------------------------------------------- coverage
  class axil_coverage extends uvm_subscriber #(axil_item);
    axil_item t;

    covergroup cg;
      cp_kind: coverpoint t.is_write { bins read = {0}; bins write = {1}; }
      cp_resp: coverpoint t.resp     { bins okay = {OKAY}; bins slverr = {SLVERR}; }
      cp_reg:  coverpoint t.addr[5:2] iff (t.addr < 8'h40) { bins r[] = {[0:15]}; }
      cp_strb: coverpoint t.strb iff (t.is_write) {
        bins none    = {4'h0};
        bins partial = {[4'h1:4'hE]};
        bins full    = {4'hF};
      }
      // Negative: AW was accepted first. Positive: W was accepted first.
      cp_order: coverpoint (t.aw_cycle - t.w_cycle) iff (t.is_write) {
        bins aw_first = {[-100:-1]};
        bins together = {0};
        bins w_first  = {[1:100]};
      }
      kind_x_resp: cross cp_kind, cp_resp;
    endgroup

    `uvm_component_utils(axil_coverage)

    function new(string name, uvm_component parent);
      super.new(name, parent);
      cg = new();
    endfunction

    function void write(axil_item t);
      this.t = t;
      cg.sample();
    endfunction

    function void report_phase(uvm_phase phase);
      `uvm_info("COV", $sformatf("functional coverage of this run: %.1f%%",
                                 cg.get_inst_coverage()), UVM_LOW)
    endfunction
  endclass

  // ---------------------------------------------------------------- env
  // There is one interface and one master, so the driver, sequencer and monitor
  // sit directly in the env instead of in a separate agent class.
  class axil_env extends uvm_env;
    uvm_sequencer #(axil_item) sqr;
    axil_driver     drv;
    axil_monitor    mon;
    axil_scoreboard scb;
    axil_coverage   cov;

    `uvm_component_utils(axil_env)

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
      sqr = new("sqr", this);
      drv = axil_driver::type_id::create("drv", this);
      mon = axil_monitor::type_id::create("mon", this);
      scb = axil_scoreboard::type_id::create("scb", this);
      cov = axil_coverage::type_id::create("cov", this);
    endfunction

    function void connect_phase(uvm_phase phase);
      drv.seq_item_port.connect(sqr.seq_item_export);
      mon.ap.connect(scb.analysis_export);
      mon.ap.connect(cov.analysis_export);
    endfunction
  endclass

  // ---------------------------------------------------------------- tests
  // Valid addresses only.
  class axil_rand_test extends uvm_test;
    axil_env env;
    axil_seq seq;

    `uvm_component_utils(axil_rand_test)

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
      env = axil_env::type_id::create("env", this);
      seq = axil_seq::type_id::create("seq");
      // If the slave never answers, stop with a fatal error instead of hanging.
      uvm_root::get().set_timeout(1ms);
    endfunction

    task run_phase(uvm_phase phase);
      phase.raise_objection(this);
      seq.start(env.sqr);
      phase.drop_objection(this);
    endtask

    // A scoreboard that saw nothing also reports no errors, so check the count.
    function void check_phase(uvm_phase phase);
      if (env.scb.n_checked != seq.n_random + 16)
        `uvm_error("TEST", $sformatf("sent %0d transactions, checked %0d",
                                     seq.n_random + 16, env.scb.n_checked))
    endfunction

    function void report_phase(uvm_phase phase);
      `uvm_info("TEST", $sformatf("transactions checked: %0d", env.scb.n_checked), UVM_LOW)
    endfunction
  endclass

  // Half of the addresses are out of range and most strobes are partial.
  class axil_error_test extends axil_rand_test;
    `uvm_component_utils(axil_error_test)

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
      // From now on the factory builds axil_err_item when asked for axil_item.
      axil_item::type_id::set_type_override(axil_err_item::get_type());
      super.build_phase(phase);
    endfunction
  endclass
endpackage
