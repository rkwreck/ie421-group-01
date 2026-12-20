`timescale 1ns/1ps
module tb_restricted_tokenizer;
  logic clk=0, rst_n=0, start, start_ready;
  always #5 clk=~clk;
  logic signed [63:0] price_mantissa;
  logic signed [31:0] quantity, number_of_orders;
  logic [7:0] entry_type, price_level, update_action;
  logic [8:0] token_out, token_count;
  logic token_out_valid, token_out_ready, token_out_last, busy, overflow_error;
  logic [8:0] expected [0:68];
  integer got;
  restricted_tokenizer dut(.*);

  always @(posedge clk) begin
    if (rst_n && token_out_valid && token_out_ready) begin
      if (token_out !== expected[got]) $fatal(1,"token %0d expected %0d got %0d",got,expected[got],token_out);
      if (token_out_last !== (got==68)) $fatal(1,"last mismatch at %0d",got);
      got=got+1;
    end
  end

  initial begin
    $readmemh("fixtures/generated/prompt0_tokens.mem", expected);
    start=0; token_out_ready=0; got=0;
    price_mantissa=-64'sd123456789; quantity=10; entry_type="0";
    price_level=1; update_action=0; number_of_orders=3;
    repeat(3) @(posedge clk); @(negedge clk); rst_n=1;
    @(negedge clk); start=1; @(negedge clk); start=0;
    while (!busy) @(negedge clk);
    token_out_ready=1;
    while (busy) @(negedge clk);
    token_out_ready=0;
    if (got != 69 || token_count != 69 || overflow_error) $fatal(1,"tokenizer count/error got=%0d count=%0d",got,token_count);
    $display("TEST_PASS tb_restricted_tokenizer tokens=%0d",got);
    $finish;
  end
  initial begin repeat(2000) @(posedge clk); $fatal(1,"watchdog"); end
endmodule
