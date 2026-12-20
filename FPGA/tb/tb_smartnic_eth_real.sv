`timescale 1ns/1ps
// End-to-end with the real transformer core: the 174-byte CME fixture goes in,
// two exact 60-byte Ethernet/IPv4/UDP SELL frames must come out. Prints the
// first accepted RX beat (ETH_INGRESS) and each frame's final accepted beat
// (ETH_FRAME) for scripts/summarize_simulation.py.
module tb_smartnic_eth_real;
  logic clk=0, rst_n=0;
  always #5 clk=~clk;
  logic [63:0] rx_tdata; logic rx_tvalid, rx_tready, rx_tlast; logic [7:0] rx_tkeep;
  logic rx_meta_valid, rx_meta_ready; logic [31:0] rx_src_ip, rx_dst_ip;
  logic [15:0] rx_src_port, rx_dst_port, rx_payload_len;
  logic [31:0] cfg_reply_src_ip, cfg_reply_dst_ip; logic [15:0] cfg_reply_src_port, cfg_reply_dst_port;
  logic [47:0] cfg_src_mac, cfg_dst_mac;
  logic [63:0] eth_tdata; logic eth_tvalid, eth_tready, eth_tlast; logic [7:0] eth_tkeep;
  logic [31:0] eth_frames_sent, eth_length_error_count, eth_dropped_frames;
  logic eth_framer_busy;
  logic [7:0] packet [0:173];
  logic [7:0] expected [0:119];
  integer frame, index, lane, cycle_no;
  bit ingress_seen = 0;

  smartnic_eth_top #(.USE_REAL_CORE(1), .FIFO_DEPTH(2)) dut(.*);

  always @(posedge clk) begin
    cycle_no <= cycle_no + 1;
    eth_tready <= (cycle_no % 5 != 2);
    // Same latency start point as tb_smartnic_processing_real: first accepted RX payload beat.
    if (rst_n && rx_tvalid && rx_tready && !ingress_seen) begin
      ingress_seen <= 1;
      $display("ETH_INGRESS cycle=%0d", cycle_no);
    end
    if (eth_tvalid && eth_tready) begin
      for (lane = 0; lane < 8; lane = lane + 1) if (eth_tkeep[lane]) begin
        if (eth_tdata[lane*8 +: 8] !== expected[frame*60 + index])
          $fatal(1, "frame %0d byte %0d expected %02x got %02x",
                 frame, index, expected[frame*60 + index], eth_tdata[lane*8 +: 8]);
        index = index + 1;
      end
      if (eth_tlast) begin
        if (index != 60 || eth_tkeep !== 8'h0f) $fatal(1, "frame %0d length/keep", frame);
        $display("ETH_FRAME frame=%0d cycles=%0d", frame, cycle_no);
        frame = frame + 1; index = 0;
      end
    end
  end

  task send_packet;
    integer i, j, n;
    begin
      @(negedge clk); rx_payload_len = 174; rx_meta_valid = 1;
      while (!rx_meta_ready) @(negedge clk);
      @(negedge clk); rx_meta_valid = 0;
      for (i = 0; i < 174; i = i + 8) begin
        n = ((174 - i) > 8) ? 8 : (174 - i); rx_tdata = 0;
        for (j = 0; j < n; j = j + 1) rx_tdata[j*8 +: 8] = packet[i + j];
        rx_tkeep = (1 << n) - 1; rx_tlast = (i + n == 174); rx_tvalid = 1;
        while (!rx_tready) @(negedge clk);
        @(negedge clk); rx_tvalid = 0; rx_tlast = 0; rx_tkeep = 0;
      end
    end
  endtask

  initial begin
    $readmemh("fixtures/generated/cme_valid.mem", packet);
    $readmemh("fixtures/generated/eth_system_expected.mem", expected);
    rx_tdata = 0; rx_tvalid = 0; rx_tlast = 0; rx_tkeep = 0; rx_meta_valid = 0;
    rx_src_ip = 32'hc0000201; rx_dst_ip = 32'he0000101; rx_src_port = 5000; rx_dst_port = 6000;
    cfg_reply_src_ip = 32'hc000020a; cfg_reply_dst_ip = 32'hc6336414;
    cfg_reply_src_port = 40000; cfg_reply_dst_port = 40001;
    cfg_src_mac = 48'h02_00_00_00_00_01; cfg_dst_mac = 48'h02_00_00_00_00_02;
    eth_tready = 0; frame = 0; index = 0; cycle_no = 0;
    repeat (4) @(posedge clk); @(negedge clk); rst_n = 1;
    send_packet();
    while (frame < 2) @(negedge clk);
    repeat (5) @(posedge clk);
    if (eth_frames_sent != 2 || eth_length_error_count != 0 || eth_dropped_frames != 0 || eth_framer_busy)
      $fatal(1, "framer counters sent=%0d err=%0d drop=%0d",
             eth_frames_sent, eth_length_error_count, eth_dropped_frames);
    $display("TEST_PASS tb_smartnic_eth_real frames=%0d", frame);
    $finish;
  end
  initial begin repeat (2500000) @(posedge clk); $fatal(1, "watchdog frames=%0d", frame); end
endmodule
