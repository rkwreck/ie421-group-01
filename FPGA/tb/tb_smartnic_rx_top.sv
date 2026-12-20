`timescale 1ns/1ps
module tb_smartnic_rx_top;
  localparam integer MAX_CASES=64, SLOT=1520, PAYLOAD_SLOT=1472;
  logic clk=0, rst_n=0; always #5 clk=~clk;
  logic [63:0] mac_rx_tdata; logic mac_rx_tvalid,mac_rx_tready;
  logic [7:0] mac_rx_tkeep; logic mac_rx_tlast,mac_rx_tuser;
  logic [63:0] rx_tdata; logic rx_tvalid,rx_tready,rx_tlast;
  logic [7:0] rx_tkeep; logic rx_meta_valid,rx_meta_ready;
  logic [31:0] rx_src_ip,rx_dst_ip; logic [15:0] rx_src_port,rx_dst_port,rx_payload_len;
  logic [7:0] frames[0:MAX_CASES*SLOT-1];
  logic [7:0] expected[0:MAX_CASES*PAYLOAD_SLOT-1];
  logic [15:0] frame_lengths[0:MAX_CASES-1],payload_lengths[0:MAX_CASES-1];
  logic accepts[0:MAX_CASES-1]; logic [1:0] stream_modes[0:MAX_CASES-1];
  logic [1:0] tuser_modes[0:MAX_CASES-1];
  logic [31:0] src_ips[0:MAX_CASES-1],dst_ips[0:MAX_CASES-1];
  logic [15:0] src_ports[0:MAX_CASES-1],dst_ports[0:MAX_CASES-1];
  integer case_count,current_case,out_index,meta_count,done_count,cycle_no;
  integer first_in_cycle,last_in_cycle,meta_cycle,first_out_cycle,last_out_cycle;
  integer previous_first_cycle,fd;
  logic [15:0] lfsr;
  logic sink_enable,stall_meta,stall_data,no_stall;
  logic hold_meta,hold_data;
  logic [31:0] held_src_ip,held_dst_ip; logic [15:0] held_src_port,held_dst_port,held_len;
  logic [63:0] held_data; logic [7:0] held_keep; logic held_last;

  smartnic_rx_top dut(.*);

  always @(posedge clk) begin
    if(!rst_n) begin
      cycle_no<=0;lfsr<=16'h1ace;rx_meta_ready<=0;rx_tready<=0;
      hold_meta<=0;hold_data<=0;
    end else begin
      cycle_no<=cycle_no+1;
      lfsr<={lfsr[14:0],lfsr[15]^lfsr[13]^lfsr[12]^lfsr[10]};
      rx_meta_ready<=sink_enable && !stall_meta && (no_stall || lfsr[0]);
      rx_tready<=sink_enable && !stall_data && (no_stall || lfsr[2:1]!=0);

      if(hold_meta) begin
        if(!rx_meta_valid || rx_src_ip!==held_src_ip || rx_dst_ip!==held_dst_ip ||
           rx_src_port!==held_src_port || rx_dst_port!==held_dst_port || rx_payload_len!==held_len)
          $fatal(1,"metadata changed while stalled case=%0d",current_case);
      end
      hold_meta<=rx_meta_valid&&!rx_meta_ready;
      held_src_ip<=rx_src_ip;held_dst_ip<=rx_dst_ip;held_src_port<=rx_src_port;
      held_dst_port<=rx_dst_port;held_len<=rx_payload_len;
      if(hold_data) begin
        if(!rx_tvalid || rx_tdata!==held_data || rx_tkeep!==held_keep || rx_tlast!==held_last)
          $fatal(1,"payload changed while stalled case=%0d",current_case);
      end
      hold_data<=rx_tvalid&&!rx_tready;
      held_data<=rx_tdata;held_keep<=rx_tkeep;held_last<=rx_tlast;

      if(rx_meta_valid&&rx_meta_ready) begin
        if(!accepts[current_case]) $fatal(1,"dropped case emitted metadata case=%0d",current_case);
        meta_count=meta_count+1;meta_cycle=cycle_no;
        if(rx_src_ip!==src_ips[current_case]||rx_dst_ip!==dst_ips[current_case]||
           rx_src_port!==src_ports[current_case]||rx_dst_port!==dst_ports[current_case]||
           rx_payload_len!==payload_lengths[current_case])
          $fatal(1,"metadata mismatch case=%0d",current_case);
      end
      if(rx_tvalid&&rx_tready) begin
        if(meta_count!=1) $fatal(1,"payload before/excess metadata case=%0d meta=%0d",current_case,meta_count);
        if (rx_tlast !== (payload_lengths[current_case]-out_index <= 8) ||
            rx_tkeep !== (payload_lengths[current_case]-out_index >= 8 ? 8'hff :
                         8'((1 << (payload_lengths[current_case]-out_index))-1)))
          $fatal(1,"incorrect keep/last case=%0d offset=%0d",current_case,out_index);
        if(out_index==0) first_out_cycle=cycle_no;
        for(integer lane=0;lane<8;lane=lane+1) if(rx_tkeep[lane]) begin
          if(out_index>=payload_lengths[current_case] ||
             rx_tdata[lane*8+:8]!==expected[current_case*PAYLOAD_SLOT+out_index])
            $fatal(1,"payload mismatch case=%0d byte=%0d",current_case,out_index);
          out_index=out_index+1;
        end
        if(rx_tlast) begin
          if(out_index!=payload_lengths[current_case]) $fatal(1,"length mismatch case=%0d",current_case);
          last_out_cycle=cycle_no;done_count=done_count+1;
        end else if(rx_tkeep!=8'hff) $fatal(1,"partial nonfinal output case=%0d",current_case);
      end
    end
  end

  task drive_frame(input integer index,input bit gaps);
    integer pos,lane,n;
    begin
      first_in_cycle=-1;last_in_cycle=-1;
      for(pos=0;pos<frame_lengths[index];pos=pos+8) begin
        if(gaps && lfsr[4]) begin
          mac_rx_tvalid=0;
          @(negedge clk);
        end
        n=((frame_lengths[index]-pos)>8)?8:(frame_lengths[index]-pos);
        mac_rx_tdata=0;
        for(lane=0;lane<n;lane=lane+1)mac_rx_tdata[lane*8+:8]=frames[index*SLOT+pos+lane];
        mac_rx_tkeep=(n==8)?8'hff:((1<<n)-1);
        if(stream_modes[index]==1 && pos+n==frame_lengths[index])mac_rx_tkeep=8'h05;
        if(stream_modes[index]==2 && pos+n==frame_lengths[index])mac_rx_tkeep=0;
        if(stream_modes[index]==3 && pos==0)mac_rx_tkeep=8'h0f;
        mac_rx_tlast=(pos+n==frame_lengths[index]);
        mac_rx_tuser=(tuser_modes[index]==1&&mac_rx_tlast)||(tuser_modes[index]==2&&pos==0);
        mac_rx_tvalid=1;
        do @(posedge clk); while(!mac_rx_tready);
        if(first_in_cycle<0)first_in_cycle=cycle_no;
        if(mac_rx_tlast)last_in_cycle=cycle_no;
        @(negedge clk);
      end
      mac_rx_tvalid=0;mac_rx_tlast=0;mac_rx_tkeep=0;mac_rx_tuser=0;
    end
  endtask

  task run_case(input integer index);
    integer limit;
    begin
      current_case=index;out_index=0;meta_count=0;done_count=0;
      meta_cycle=-1;first_out_cycle=-1;last_out_cycle=-1;
      no_stall=(index==0||index==19||index==20);
      drive_frame(index,!no_stall);
      limit=0;
      if(accepts[index]) begin
        while(done_count==0&&limit<12000)begin @(negedge clk);limit=limit+1;end
        if(done_count!=1||meta_count!=1)$fatal(1,"accepted case timeout/count case=%0d state=%0d fv=%0b bad=%0b flen=%0d eth=%0b ip=%0b uh=%0b ulen=%0d plen=%0d cidx=%0d sum=%h",
          index,dut.state,dut.frame_valid,dut.frame_bad,dut.frame_len,dut.ethernet_valid,
          dut.ipv4_valid,dut.udp_header_valid,dut.udp_len,dut.parsed_payload_len,
          dut.checksum_index,dut.checksum_sum);
        if(no_stall)$display("RX_METRIC case=%0d first_in=%0d last_in=%0d meta=%0d first_out=%0d last_out=%0d full=%0d post_last=%0d interval=%0d",
          index,first_in_cycle,last_in_cycle,meta_cycle,first_out_cycle,last_out_cycle,
          last_out_cycle-first_in_cycle,first_out_cycle-last_in_cycle,
          (previous_first_cycle<0)?0:first_in_cycle-previous_first_cycle);
        if(no_stall) previous_first_cycle=first_in_cycle;
      end else begin
        while(!mac_rx_tready&&limit<12000)begin @(negedge clk);limit=limit+1;end
        repeat(8)@(negedge clk);
        if(meta_count!=0||done_count!=0)$fatal(1,"drop leaked output case=%0d",index);
      end
      while(!mac_rx_tready)@(negedge clk);
    end
  endtask

  task pulse_reset;
    begin
      @(negedge clk);rst_n=0;mac_rx_tvalid=0;mac_rx_tlast=0;mac_rx_tuser=0;
      repeat(3)@(negedge clk);rst_n=1;previous_first_cycle=-1;repeat(2)@(negedge clk);
    end
  endtask

  task exercise_long_holds;
    begin
      current_case=0;out_index=0;meta_count=0;done_count=0;
      no_stall=1;stall_meta=1;stall_data=1;
      drive_frame(0,0);
      while(!rx_meta_valid)@(negedge clk);
      repeat(32)begin
        @(negedge clk);
        if(!rx_meta_valid || rx_tvalid || mac_rx_tready)
          $fatal(1,"ownership during metadata hold");
      end
      stall_meta=0;
      while(!rx_tvalid)@(negedge clk);
      repeat(32)begin
        @(negedge clk);
        if(!rx_tvalid || !rx_tlast || mac_rx_tready)
          $fatal(1,"ownership during final payload hold");
      end
      stall_data=0;
      while(!mac_rx_tready)@(negedge clk);
      if(done_count!=1 || meta_count!=1)$fatal(1,"held packet was lost");
    end
  endtask

  task reset_scenarios;
    begin
      current_case=0;accepts[0]=0;no_stall=1;
      @(negedge clk);mac_rx_tdata=64'h0123456789abcdef;mac_rx_tkeep=8'hff;
      mac_rx_tvalid=1;mac_rx_tlast=0;@(negedge clk);pulse_reset();accepts[0]=1;run_case(0);

      @(negedge clk);mac_rx_tvalid=1;mac_rx_tkeep=8'hff;mac_rx_tuser=1;
      @(negedge clk);mac_rx_tvalid=0;mac_rx_tuser=0;
      if(!dut.frame_store.capture_bad)$fatal(1,"drain reset was not exercised");
      pulse_reset();run_case(0);

      current_case=20;accepts[20]=0;no_stall=1;drive_frame(20,0);
      repeat(8)@(negedge clk);pulse_reset();accepts[20]=1;run_case(0);

      current_case=0;accepts[0]=0;stall_meta=1;drive_frame(0,0);
      while(!rx_meta_valid)@(negedge clk);pulse_reset();stall_meta=0;accepts[0]=1;run_case(0);

      current_case=0;accepts[0]=1;stall_data=1;drive_frame(0,0);
      while(!rx_tvalid)@(negedge clk);repeat(3)@(negedge clk);pulse_reset();stall_data=0;accepts[0]=1;run_case(0);
    end
  endtask

  initial begin
    $readmemh("fixtures/generated/rx_frames.mem",frames);
    $readmemh("fixtures/generated/rx_expected_payloads.mem",expected);
    $readmemh("fixtures/generated/rx_frame_lengths.mem",frame_lengths);
    $readmemh("fixtures/generated/rx_payload_lengths.mem",payload_lengths);
    $readmemh("fixtures/generated/rx_accepts.mem",accepts);
    $readmemh("fixtures/generated/rx_stream_modes.mem",stream_modes);
    $readmemh("fixtures/generated/rx_tuser_modes.mem",tuser_modes);
    $readmemh("fixtures/generated/rx_src_ips.mem",src_ips);
    $readmemh("fixtures/generated/rx_dst_ips.mem",dst_ips);
    $readmemh("fixtures/generated/rx_src_ports.mem",src_ports);
    $readmemh("fixtures/generated/rx_dst_ports.mem",dst_ports);
    fd=$fopen("fixtures/generated/rx_case_count.txt","r");
    if(fd==0||$fscanf(fd,"%d",case_count)!=1)$fatal(1,"case count");$fclose(fd);
    mac_rx_tdata=0;mac_rx_tvalid=0;mac_rx_tkeep=0;mac_rx_tlast=0;mac_rx_tuser=0;
    sink_enable=1;stall_meta=0;stall_data=0;no_stall=0;current_case=0;
    out_index=0;meta_count=0;done_count=0;cycle_no=0;previous_first_cycle=-1;
    repeat(4)@(negedge clk);rst_n=1;repeat(2)@(negedge clk);
    for(integer index=0;index<case_count;index=index+1)run_case(index);
    for(integer sample=0;sample<3;sample++) begin
      previous_first_cycle=-1;
      run_case(sample==0 ? 0 : 18+sample);
      run_case(sample==0 ? 0 : 18+sample);
    end
    exercise_long_holds();
    reset_scenarios();
    $display("TEST_PASS tb_smartnic_rx_top cases=%0d reset_scenarios=5 seed=16'h1ace",case_count);
    $finish;
  end
  initial begin repeat(200000)@(posedge clk);$fatal(1,"watchdog case=%0d",current_case);end
endmodule
