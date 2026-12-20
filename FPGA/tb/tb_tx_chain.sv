`timescale 1ns/1ps
// udp_formatter -> eth_ipv4_tx_framer chain. Drives BUY, SELL, SELL (the
// formatter golden cases) plus one invalid class, with random sink
// backpressure, and checks the exact Ethernet frames (golden cases 0..2).
module tb_tx_chain;
  logic clk = 0, rst_n = 0;
  always #5 clk = ~clk;

  logic start, start_ready;
  logic [31:0] packet_seq, rpt_seq;
  logic signed [31:0] security_id;
  logic [1:0] class_id;
  logic [31:0] cfg_reply_src_ip = 32'hc000020a, cfg_reply_dst_ip = 32'hc6336414;
  logic [15:0] cfg_reply_src_port = 16'd40000, cfg_reply_dst_port = 16'd40001;
  logic [47:0] cfg_src_mac = 48'h02_00_00_00_00_01, cfg_dst_mac = 48'h02_00_00_00_00_02;

  // formatter -> framer
  logic [63:0] u_tdata; logic u_tvalid, u_tready, u_tlast; logic [7:0] u_tkeep;
  logic u_meta_valid, u_meta_ready; logic [31:0] u_src_ip, u_dst_ip; logic [15:0] u_udp_len;
  logic [31:0] invalid_class_count; logic fmt_busy;
  // framer -> sink
  logic [63:0] m_tdata; logic m_tvalid, m_tready, m_tlast; logic [7:0] m_tkeep;
  logic [31:0] frames_sent, length_error_count, dropped_frames; logic framer_busy;

  udp_formatter fmt (
    .clk, .rst_n, .start, .start_ready, .packet_seq, .security_id, .rpt_seq, .class_id,
    .cfg_reply_src_ip, .cfg_reply_dst_ip, .cfg_reply_src_port, .cfg_reply_dst_port,
    .tx_tdata(u_tdata), .tx_tvalid(u_tvalid), .tx_tready(u_tready), .tx_tlast(u_tlast),
    .tx_tkeep(u_tkeep), .tx_meta_valid(u_meta_valid), .tx_meta_ready(u_meta_ready),
    .tx_src_ip(u_src_ip), .tx_dst_ip(u_dst_ip), .tx_udp_len(u_udp_len),
    .invalid_class_count, .busy(fmt_busy));

  eth_ipv4_tx_framer framer (
    .clk, .rst_n, .cfg_src_mac, .cfg_dst_mac,
    .s_meta_valid(u_meta_valid), .s_meta_ready(u_meta_ready),
    .s_src_ip(u_src_ip), .s_dst_ip(u_dst_ip), .s_udp_len(u_udp_len),
    .s_tdata(u_tdata), .s_tvalid(u_tvalid), .s_tready(u_tready), .s_tlast(u_tlast), .s_tkeep(u_tkeep),
    .m_tdata, .m_tvalid, .m_tready, .m_tlast, .m_tkeep,
    .frames_sent, .length_error_count, .dropped_frames, .busy(framer_busy));

  logic [7:0] expected [0:4095];  // all golden frames; cases 0..2 are 60 bytes each
  int frame_no = 0, index = 0;

  always @(negedge clk) m_tready <= ($urandom_range(99) < 60);

  always @(posedge clk) if (rst_n && m_tvalid && m_tready) begin
    for (int lane = 0; lane < 8; lane = lane + 1) if (m_tkeep[lane]) begin
      if (m_tdata[lane*8 +: 8] !== expected[frame_no*60 + index])
        $fatal(1, "frame %0d byte %0d expected %02x got %02x",
               frame_no, index, expected[frame_no*60 + index], m_tdata[lane*8 +: 8]);
      index = index + 1;
    end
    if (m_tlast) begin
      if (index != 60 || m_tkeep !== 8'h0f) $fatal(1, "frame %0d length %0d keep %02x", frame_no, index, m_tkeep);
      frame_no = frame_no + 1; index = 0;
    end
  end

  task automatic request(input logic [31:0] seq, input int sec, input logic [31:0] rpt, input logic [1:0] cls);
    @(negedge clk); while (!start_ready) @(negedge clk);
    packet_seq = seq; security_id = sec; rpt_seq = rpt; class_id = cls; start = 1;
    @(negedge clk); start = 0;
  endtask

  initial begin
    $readmemh("fixtures/generated/eth_out.mem", expected);
    start = 0; packet_seq = 0; security_id = 0; rpt_seq = 0; class_id = 0;
    repeat (3) @(posedge clk); @(negedge clk); rst_n = 1;
    request(32'h10203040, -42, 7, 2'd0);   // BUY
    request(32'h10203040, -42, 7, 2'd3);   // invalid class: formatter emits nothing
    request(32'h10203040, -42, 7, 2'd1);   // SELL
    request(32'h10203040, 123, 8, 2'd1);   // SELL
    while (frame_no < 3) @(posedge clk);
    repeat (20) @(posedge clk);
    if (frame_no != 3 || frames_sent != 3 || invalid_class_count != 1 ||
        length_error_count != 0 || dropped_frames != 0 || framer_busy || fmt_busy)
      $fatal(1, "chain counters frames=%0d sent=%0d invalid=%0d err=%0d drop=%0d",
             frame_no, frames_sent, invalid_class_count, length_error_count, dropped_frames);
    $display("TEST_PASS tb_tx_chain frames=%0d t=%0t", frame_no, $time);
    $finish;
  end
  initial begin repeat (20000) @(posedge clk); $fatal(1, "watchdog frames=%0d", frame_no); end
endmodule
