`timescale 1ns/1ps
module tb_udp_formatter;
  logic clk=0, rst_n=0, start, start_ready;
  always #5 clk=~clk;
  logic [31:0] packet_seq, cfg_reply_src_ip, cfg_reply_dst_ip;
  logic signed [31:0] security_id;
  logic [31:0] rpt_seq;
  logic [1:0] class_id;
  logic [15:0] cfg_reply_src_port, cfg_reply_dst_port;
  logic [63:0] tx_tdata;
  logic tx_tvalid,tx_tready,tx_tlast,tx_meta_valid,tx_meta_ready,busy;
  logic [7:0] tx_tkeep;
  logic [31:0] tx_src_ip,tx_dst_ip,invalid_class_count;
  logic [15:0] tx_udp_len;
  logic [7:0] expected [0:22];
  integer index,lane;
  udp_formatter dut(.*);

  always @(posedge clk) begin
    if (rst_n && tx_tvalid && tx_tready) begin
      for(lane=0;lane<8;lane=lane+1) if(tx_tkeep[lane]) begin
        if(tx_tdata[lane*8 +: 8]!==expected[index]) $fatal(1,"UDP byte %0d expected %02x got %02x",index,expected[index],tx_tdata[lane*8 +: 8]);
        index=index+1;
      end
      if(tx_tlast && tx_tkeep!==8'h7f) $fatal(1,"BUY keep");
    end
  end

  initial begin
    $readmemh("fixtures/generated/udp_buy.mem", expected);
    start=0; tx_tready=0; tx_meta_ready=0; index=0;
    packet_seq=32'h10203040; security_id=-42; rpt_seq=7; class_id=0;
    cfg_reply_src_ip=32'hc000020a; cfg_reply_dst_ip=32'hc6336414;
    cfg_reply_src_port=40000; cfg_reply_dst_port=40001;
    repeat(3) @(posedge clk); @(negedge clk); rst_n=1;
    @(negedge clk); start=1; @(negedge clk); start=0;
    repeat(3) @(negedge clk);
    if (!tx_meta_valid || tx_tvalid) $fatal(1,"metadata ordering");
    tx_meta_ready=1; @(negedge clk); tx_meta_ready=0;
    tx_tready=1;
    while (busy) @(negedge clk);
    if(index!=23 || tx_udp_len!=23 || tx_src_ip!=cfg_reply_src_ip || tx_dst_ip!=cfg_reply_dst_ip) $fatal(1,"UDP metadata/count");
    $display("TEST_PASS tb_udp_formatter bytes=%0d",index);
    $finish;
  end
  initial begin repeat(1000) @(posedge clk); $fatal(1,"watchdog"); end
endmodule
