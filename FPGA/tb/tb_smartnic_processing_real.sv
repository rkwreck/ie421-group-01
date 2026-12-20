`timescale 1ns/1ps
module tb_smartnic_processing_real;
  logic clk=0,rst_n=0;
  always #5 clk=~clk;
  logic [63:0] rx_tdata; logic rx_tvalid,rx_tready,rx_tlast; logic [7:0] rx_tkeep;
  logic rx_meta_valid,rx_meta_ready; logic [31:0] rx_src_ip,rx_dst_ip;
  logic [15:0] rx_src_port,rx_dst_port,rx_payload_len;
  logic [31:0] cfg_reply_src_ip,cfg_reply_dst_ip; logic [15:0] cfg_reply_src_port,cfg_reply_dst_port;
  logic [63:0] tx_tdata; logic tx_tvalid,tx_tready,tx_tlast; logic [7:0] tx_tkeep;
  logic tx_meta_valid,tx_meta_ready; logic [31:0] tx_src_ip,tx_dst_ip; logic [15:0] tx_udp_len;
  logic [7:0] packet[0:173], expected0[0:23], expected1[0:23];
  integer datagram,index,lane,cycle_no;
  bit ingress_seen = 0;
  smartnic_processing_top #(.USE_REAL_CORE(1),.FIFO_DEPTH(2)) dut(.*);

  always @(posedge clk) begin
    cycle_no<=cycle_no+1;
    tx_tready <= (cycle_no%5!=2);
    tx_meta_ready <= (cycle_no%3!=1);
    if(rst_n && rx_tvalid && rx_tready && !ingress_seen) begin
      ingress_seen <= 1;
      $display("REAL_INGRESS cycle=%0d",cycle_no);
    end
    if(tx_tvalid && tx_tready) begin
      for(lane=0;lane<8;lane=lane+1) if(tx_tkeep[lane]) begin
        if(tx_tdata[lane*8 +:8] !== ((datagram==0)?expected0[index]:expected1[index]))
          $fatal(1,"datagram %0d byte %0d mismatch",datagram,index);
        index=index+1;
      end
      if(tx_tlast) begin
        if(index!=24 || tx_tkeep!=8'hff) $fatal(1,"datagram length/keep");
        $display("REAL_PACKET datagram=%0d cycles=%0d",datagram,cycle_no);
        datagram=datagram+1; index=0;
      end
    end
  end

  task send_packet;
    integer i,j,n;
    begin
      @(negedge clk);rx_payload_len=174;rx_meta_valid=1;
      while(!rx_meta_ready) @(negedge clk);
      @(negedge clk);rx_meta_valid=0;
      for(i=0;i<174;i=i+8) begin
        n=((174-i)>8)?8:(174-i);rx_tdata=0;
        for(j=0;j<n;j=j+1)rx_tdata[j*8+:8]=packet[i+j];
        rx_tkeep=(1<<n)-1;rx_tlast=(i+n==174);rx_tvalid=1;
        while(!rx_tready)@(negedge clk);
        @(negedge clk);rx_tvalid=0;rx_tlast=0;rx_tkeep=0;
      end
    end
  endtask

  initial begin
    $readmemh("fixtures/generated/cme_valid.mem",packet);
    $readmemh("fixtures/generated/udp_sell_first.mem",expected0);
    $readmemh("fixtures/generated/udp_sell.mem",expected1);
    rx_tdata=0;rx_tvalid=0;rx_tlast=0;rx_tkeep=0;rx_meta_valid=0;
    rx_src_ip=32'hc0000201;rx_dst_ip=32'he0000101;rx_src_port=5000;rx_dst_port=6000;
    cfg_reply_src_ip=32'hc000020a;cfg_reply_dst_ip=32'hc6336414;
    cfg_reply_src_port=40000;cfg_reply_dst_port=40001;
    tx_tready=0;tx_meta_ready=0;datagram=0;index=0;cycle_no=0;
    repeat(4)@(posedge clk);@(negedge clk);rst_n=1;
    send_packet();
    while(datagram<2)@(negedge clk);
    repeat(5)@(posedge clk);
    $display("TEST_PASS tb_smartnic_processing_real datagrams=%0d",datagram);
    $finish;
  end
  initial begin repeat(2500000)@(posedge clk);$fatal(1,"watchdog datagrams=%0d",datagram);end
endmodule
