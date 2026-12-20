`timescale 1ns/1ps
module tb_cme_sbe_decoder;
  import smartnic_pkg::*;
  logic clk=0,rst_n=0;
  always #5 clk=~clk;
  logic [63:0] rx_tdata; logic rx_tvalid,rx_tready,rx_tlast; logic [7:0] rx_tkeep;
  logic rx_meta_valid,rx_meta_ready; logic [31:0] rx_src_ip,rx_dst_ip;
  logic [15:0] rx_src_port,rx_dst_port,rx_payload_len;
  logic [DECODED_ENTRY_W-1:0] entry_data; logic entry_valid,entry_ready;
  logic [31:0] packets_received,packets_valid,packets_malformed,entries_emitted,entries_unsupported;
  logic [7:0] valid_mem[0:173], bad_mem[0:172];
  decoded_entry_t rec;
  integer seen,cycle_no;
  cme_sbe_decoder dut(.*);

  always @(posedge clk) begin
    cycle_no <= cycle_no+1;
    entry_ready <= (cycle_no % 4 != 1);
    if(entry_valid && entry_ready) begin
      rec = entry_data;
      if(seen==0) begin
        if(rec.price_mantissa!==-64'sd123456789 || rec.quantity!==10 || rec.security_id!==-42 || rec.rpt_seq!==7 || rec.entry_type!=="0") $fatal(1,"first record mismatch");
      end else if(seen==1) begin
        if(rec.price_mantissa!==64'sd987654321 || rec.quantity!==20 || rec.security_id!==123 || rec.rpt_seq!==8 || rec.entry_type!=="1") $fatal(1,"second record mismatch");
      end else $fatal(1,"extra record");
      seen=seen+1;
    end
  end

  task send_packet(input integer count,input bit bad);
    integer i,j,n;
    begin
      @(negedge clk); rx_payload_len=count; rx_meta_valid=1;
      while(!rx_meta_ready) @(negedge clk);
      @(negedge clk); rx_meta_valid=0;
      for(i=0;i<count;i=i+8) begin
        n=((count-i)>8)?8:(count-i);
        rx_tdata=0;
        for(j=0;j<n;j=j+1) rx_tdata[j*8 +:8]=bad?bad_mem[i+j]:valid_mem[i+j];
        rx_tkeep=(1<<n)-1; rx_tlast=(i+n==count); rx_tvalid=1;
        while(!rx_tready) @(negedge clk);
        @(negedge clk); rx_tvalid=0; rx_tlast=0; rx_tkeep=0;
      end
    end
  endtask

  initial begin
    $readmemh("fixtures/generated/cme_valid.mem",valid_mem);
    $readmemh("fixtures/generated/cme_truncated.mem",bad_mem);
    rx_tdata=0;rx_tvalid=0;rx_tlast=0;rx_tkeep=0;rx_meta_valid=0;
    rx_src_ip=32'hc0000201;rx_dst_ip=32'he0000101;rx_src_port=5000;rx_dst_port=6000;
    entry_ready=0;seen=0;cycle_no=0;
    repeat(3) @(posedge clk); @(negedge clk);rst_n=1;
    send_packet(174,0);
    while(seen<2) @(negedge clk);
    while(!rx_meta_ready) @(negedge clk);
    if(entries_unsupported!=1 || packets_valid!=1) $fatal(1,"valid counters unsupported=%0d valid=%0d",entries_unsupported,packets_valid);
    send_packet(173,1);
    while(packets_malformed<1) @(negedge clk);
    repeat(10) @(negedge clk);
    if(seen!=2 || packets_received!=2) $fatal(1,"malformed emitted or count error");
    $display("TEST_PASS tb_cme_sbe_decoder records=%0d malformed=%0d",seen,packets_malformed);
    $finish;
  end
  initial begin repeat(10000) @(posedge clk); $fatal(1,"watchdog"); end
endmodule
