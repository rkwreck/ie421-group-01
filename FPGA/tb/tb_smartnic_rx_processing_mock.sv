`timescale 1ns/1ps
module tb_smartnic_rx_processing_mock;
  logic clk=0,rst_n=0; always #5 clk=~clk;
  logic [63:0] mac_rx_tdata; logic mac_rx_tvalid,mac_rx_tready;
  logic [7:0] mac_rx_tkeep; logic mac_rx_tlast,mac_rx_tuser;
  logic [31:0] cfg_reply_src_ip,cfg_reply_dst_ip; logic [15:0] cfg_reply_src_port,cfg_reply_dst_port;
  logic [63:0] tx_tdata; logic tx_tvalid,tx_tready,tx_tlast; logic [7:0] tx_tkeep;
  logic tx_meta_valid,tx_meta_ready; logic [31:0] tx_src_ip,tx_dst_ip; logic [15:0] tx_udp_len;
  logic [7:0] burst_frame[0:287],bad_frame[0:215],expected[0:143];
  integer datagrams,byte_index,cycle_no;
  smartnic_rx_processing_top #(.USE_REAL_CORE(0),.FIFO_DEPTH(1)) dut(.*);

  always @(posedge clk) begin
    if(!rst_n)begin cycle_no<=0;tx_tready<=0;tx_meta_ready<=0;end else begin
      cycle_no<=cycle_no+1;tx_tready<=(cycle_no%4!=1);tx_meta_ready<=(cycle_no%3!=0);
      if(tx_meta_valid&&tx_meta_ready)
        if(tx_src_ip!=32'hc000020a||tx_dst_ip!=32'hc6336414||tx_udp_len!=24)
          $fatal(1,"mock metadata mismatch");
      if(tx_tvalid&&tx_tready)begin
        for(integer lane=0;lane<8;lane=lane+1)if(tx_tkeep[lane])begin
          if(tx_tdata[lane*8+:8]!==expected[byte_index])
            $fatal(1,"mock byte mismatch datagram=%0d byte=%0d",datagrams,byte_index);
          byte_index=byte_index+1;
        end
        if(tx_tlast)begin
          if(byte_index!=(datagrams+1)*24||tx_tkeep!=8'hff)$fatal(1,"mock framing");
          datagrams=datagrams+1;
        end
      end
    end
  end

  task send_frame(input bit bad);
    integer count,pos,n,lane;
    begin
      count=bad?216:288;
      for(pos=0;pos<count;pos=pos+8)begin
        @(negedge clk);mac_rx_tdata=0;n=((count-pos)>8)?8:(count-pos);
        for(lane=0;lane<n;lane=lane+1)
          mac_rx_tdata[lane*8+:8]=bad?bad_frame[pos+lane]:burst_frame[pos+lane];
        mac_rx_tkeep=(n==8)?8'hff:((1<<n)-1);mac_rx_tlast=(pos+n==count);
        mac_rx_tvalid=1;while(!mac_rx_tready)@(negedge clk);
        @(negedge clk);mac_rx_tvalid=0;mac_rx_tlast=0;mac_rx_tkeep=0;
      end
    end
  endtask

  initial begin
    $readmemh("fixtures/generated/rx_burst_frame.mem",burst_frame);
    $readmemh("fixtures/generated/rx_cme_bad_frame.mem",bad_frame);
    $readmemh("fixtures/generated/rx_mock_expected.mem",expected);
    mac_rx_tdata=0;mac_rx_tvalid=0;mac_rx_tkeep=0;mac_rx_tlast=0;mac_rx_tuser=0;
    cfg_reply_src_ip=32'hc000020a;cfg_reply_dst_ip=32'hc6336414;
    cfg_reply_src_port=40000;cfg_reply_dst_port=40001;
    datagrams=0;byte_index=0;cycle_no=0;
    repeat(4)@(negedge clk);rst_n=1;
    send_frame(1);while(!mac_rx_tready)@(negedge clk);repeat(20)@(negedge clk);
    if(datagrams!=0 || dut.processing.decoder.packets_received!=0)
      $fatal(1,"malformed network frame reached mock processing");
    send_frame(0);while(datagrams<6)@(negedge clk);
    if(dut.processing.full_cycles==0||dut.processing.high_water!=1)
      $fatal(1,"mock FIFO stress missing");
    $display("TEST_PASS tb_smartnic_rx_processing_mock datagrams=%0d bytes=%0d full_cycles=%0d",
      datagrams,byte_index,dut.processing.full_cycles);
    $finish;
  end
  initial begin repeat(30000)@(posedge clk);$fatal(1,"mock watchdog datagrams=%0d",datagrams);end
endmodule
