`timescale 1ns/1ps
module tb_smartnic_rx_processing_real;
  logic clk=0,rst_n=0; always #5 clk=~clk;
  logic [63:0] mac_rx_tdata; logic mac_rx_tvalid,mac_rx_tready;
  logic [7:0] mac_rx_tkeep; logic mac_rx_tlast,mac_rx_tuser;
  logic [31:0] cfg_reply_src_ip,cfg_reply_dst_ip; logic [15:0] cfg_reply_src_port,cfg_reply_dst_port;
  logic [63:0] tx_tdata; logic tx_tvalid,tx_tready,tx_tlast; logic [7:0] tx_tkeep;
  logic tx_meta_valid,tx_meta_ready; logic [31:0] tx_src_ip,tx_dst_ip; logic [15:0] tx_udp_len;
  logic [7:0] frame[0:215],bad_frame[0:215],expected0[0:23],expected1[0:23];
  integer datagram,index,cycle_no,first_ingress_cycle;
  smartnic_rx_processing_top #(.USE_REAL_CORE(1),.FIFO_DEPTH(2)) dut(.*);

  always @(posedge clk) begin
    if(!rst_n)begin cycle_no<=0;tx_tready<=0;tx_meta_ready<=0;end else begin
      cycle_no<=cycle_no+1;tx_tready<=(cycle_no%5!=2);tx_meta_ready<=(cycle_no%3!=1);
      if(tx_meta_valid&&tx_meta_ready)
        if(tx_src_ip!=32'hc000020a||tx_dst_ip!=32'hc6336414||tx_udp_len!=24)
          $fatal(1,"real metadata mismatch");
      if(tx_tvalid&&tx_tready)begin
        for(integer lane=0;lane<8;lane=lane+1)if(tx_tkeep[lane])begin
          if(tx_tdata[lane*8+:8]!==((datagram==0)?expected0[index]:expected1[index]))
            $fatal(1,"real datagram=%0d byte=%0d mismatch",datagram,index);
          index=index+1;
        end
        if(tx_tlast)begin
          if(index!=24||tx_tkeep!=8'hff)$fatal(1,"real framing");
          $display("RX_REAL_METRIC datagram=%0d ingress_first=%0d completion=%0d cycles=%0d",
            datagram,first_ingress_cycle,cycle_no,cycle_no-first_ingress_cycle);
          datagram=datagram+1;index=0;
        end
      end
    end
  end

  task send_frame(input bit bad);
    integer pos,n,lane;
    begin
      for(pos=0;pos<216;pos=pos+8)begin
        @(negedge clk);mac_rx_tdata=0;n=((216-pos)>8)?8:(216-pos);
        for(lane=0;lane<n;lane=lane+1)
          mac_rx_tdata[lane*8+:8]=bad?bad_frame[pos+lane]:frame[pos+lane];
        mac_rx_tkeep=(n==8)?8'hff:((1<<n)-1);mac_rx_tlast=(pos+n==216);
        mac_rx_tvalid=1;while(!mac_rx_tready)@(negedge clk);
        if(pos==0&&!bad)first_ingress_cycle=cycle_no;
        @(negedge clk);mac_rx_tvalid=0;mac_rx_tlast=0;mac_rx_tkeep=0;
      end
    end
  endtask

  initial begin
    $readmemh("fixtures/generated/rx_cme_frame.mem",frame);
    $readmemh("fixtures/generated/rx_cme_bad_frame.mem",bad_frame);
    $readmemh("fixtures/generated/udp_sell_first.mem",expected0);
    $readmemh("fixtures/generated/udp_sell.mem",expected1);
    mac_rx_tdata=0;mac_rx_tvalid=0;mac_rx_tkeep=0;mac_rx_tlast=0;mac_rx_tuser=0;
    cfg_reply_src_ip=32'hc000020a;cfg_reply_dst_ip=32'hc6336414;
    cfg_reply_src_port=40000;cfg_reply_dst_port=40001;
    datagram=0;index=0;cycle_no=0;first_ingress_cycle=0;
    repeat(4)@(negedge clk);rst_n=1;
    send_frame(1);while(!mac_rx_tready)@(negedge clk);repeat(20)@(negedge clk);
    if(datagram!=0 || dut.processing.decoder.packets_received!=0)
      $fatal(1,"malformed network frame reached real processing");
    send_frame(0);while(datagram<2)@(negedge clk);repeat(5)@(posedge clk);
    $display("TEST_PASS tb_smartnic_rx_processing_real datagrams=%0d",datagram);
    $finish;
  end
  initial begin repeat(2600000)@(posedge clk);$fatal(1,"real RX watchdog datagrams=%0d",datagram);end
endmodule
