`timescale 1ns/1ps
module tb_llm_stream_wrapper_real;
  logic clk=0,rst_n=0;
  always #5 clk=~clk;
  logic [8:0] token_in,token_out;
  logic token_in_valid,token_in_ready,token_in_last;
  logic token_out_valid,token_out_ready,token_out_last,busy,context_error;
  logic [31:0] core_cycles;
  logic [8:0] prompt0[0:68];
  logic [8:0] prompt1[0:67];
  integer request_no;
  llm_stream_wrapper #(.USE_REAL_CORE(1)) dut(.*);

  task send_request(input integer which,input integer count);
    integer i;
    begin
      for(i=0;i<count;i=i+1) begin
        @(negedge clk);
        while(!token_in_ready) @(negedge clk);
        token_in=(which==0)?prompt0[i]:prompt1[i];
        token_in_last=(i==count-1);
        token_in_valid=1;
        @(negedge clk);
        token_in_valid=0; token_in_last=0;
      end
      while(!token_out_valid) @(negedge clk);
      if(token_out!==9'd445 || !token_out_last)
        $fatal(1,"request %0d expected label token 445 got %0d",request_no,token_out);
      $display("REAL_RESULT request=%0d vector=%0d token=%0d core_cycles=%0d",request_no,which,token_out,core_cycles);
      token_out_ready=1;
      @(negedge clk); token_out_ready=0;
      while(busy) @(negedge clk);
      request_no=request_no+1;
    end
  endtask

  initial begin
    $readmemh("fixtures/generated/prompt0_tokens.mem",prompt0);
    $readmemh("fixtures/generated/prompt1_tokens.mem",prompt1);
    token_in=0;token_in_valid=0;token_in_last=0;token_out_ready=0;request_no=0;
    repeat(4) @(posedge clk); @(negedge clk);rst_n=1;
    send_request(0,69);
    send_request(1,68);
    send_request(0,69);
    if(context_error) $fatal(1,"wrapper context error");
    $display("TEST_PASS tb_llm_stream_wrapper_real A-B-A context isolation");
    $finish;
  end
  initial begin repeat(4000000) @(posedge clk); $fatal(1,"watchdog request=%0d",request_no); end
endmodule
