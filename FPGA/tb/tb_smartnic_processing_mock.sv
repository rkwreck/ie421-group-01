`timescale 1ns/1ps
module tb_smartnic_processing_mock;
  logic clk=0,rst_n=0; always #5 clk=~clk;
  logic [63:0] rx_tdata; logic rx_tvalid,rx_tready,rx_tlast; logic [7:0] rx_tkeep;
  logic rx_meta_valid,rx_meta_ready; logic [31:0] rx_src_ip,rx_dst_ip;
  logic [15:0] rx_src_port,rx_dst_port,rx_payload_len;
  logic [31:0] cfg_reply_src_ip,cfg_reply_dst_ip; logic [15:0] cfg_reply_src_port,cfg_reply_dst_port;
  logic [63:0] tx_tdata; logic tx_tvalid,tx_tready,tx_tlast; logic [7:0] tx_tkeep;
  logic tx_meta_valid,tx_meta_ready; logic [31:0] tx_src_ip,tx_dst_ip; logic [15:0] tx_udp_len;
  logic [7:0] burst[0:245],bad[0:172];
  integer datagrams,bytes,cycle_no;
  smartnic_processing_top #(.USE_REAL_CORE(0),.FIFO_DEPTH(1)) dut(.*);

  always @(posedge clk) begin
    cycle_no<=cycle_no+1;
    if(cycle_no>250) begin
      tx_meta_ready<=1;
      tx_tready<=(cycle_no%4!=1);
    end
    if(tx_tvalid&&tx_tready) begin
      bytes=bytes+$countones(tx_tkeep);
      if(tx_tlast) begin
        if(bytes!=24||tx_tkeep!=8'hff||tx_udp_len!=24) $fatal(1,"mock UDP framing");
        datagrams=datagrams+1;bytes=0;
      end
    end
  end

  task send(input integer count,input bit malformed);
    integer i,j,n;
    begin
      @(negedge clk);rx_payload_len=count;rx_meta_valid=1;
      while(!rx_meta_ready)@(negedge clk);@(negedge clk);rx_meta_valid=0;
      for(i=0;i<count;i=i+8)begin
        n=((count-i)>8)?8:(count-i);rx_tdata=0;
        for(j=0;j<n;j=j+1)rx_tdata[j*8+:8]=malformed?bad[i+j]:burst[i+j];
        rx_tkeep=(1<<n)-1;rx_tlast=(i+n==count);rx_tvalid=1;
        while(!rx_tready)@(negedge clk);@(negedge clk);rx_tvalid=0;rx_tlast=0;rx_tkeep=0;
      end
    end
  endtask

  initial begin
    $readmemh("fixtures/generated/cme_burst.mem",burst);
    $readmemh("fixtures/generated/cme_truncated.mem",bad);
    rx_tdata=0;rx_tvalid=0;rx_tlast=0;rx_tkeep=0;rx_meta_valid=0;
    rx_src_ip=32'hc0000201;rx_dst_ip=32'he0000101;rx_src_port=5000;rx_dst_port=6000;
    cfg_reply_src_ip=32'hc000020a;cfg_reply_dst_ip=32'hc6336414;
    cfg_reply_src_port=40000;cfg_reply_dst_port=40001;
    tx_tready=0;tx_meta_ready=0;datagrams=0;bytes=0;cycle_no=0;
    repeat(4)@(posedge clk);@(negedge clk);rst_n=1;
    send(173,1);repeat(20)@(posedge clk);
    if(datagrams!=0)$fatal(1,"malformed packet emitted output");
    send(246,0);
    while(datagrams<6)@(negedge clk);
    if(dut.full_cycles==0||dut.high_water!=1)$fatal(1,"FIFO stress not reached full=%0d high=%0d",dut.full_cycles,dut.high_water);
    $display("TEST_PASS tb_smartnic_processing_mock datagrams=%0d full_cycles=%0d",datagrams,dut.full_cycles);
    $finish;
  end
  initial begin repeat(20000)@(posedge clk);$fatal(1,"watchdog datagrams=%0d",datagrams);end
endmodule
