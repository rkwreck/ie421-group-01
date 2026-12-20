`timescale 1ns/1ps
module tb_market_data_fifo;
  logic clk=0, rst_n=0;
  always #5 clk=~clk;
  logic [7:0] in_data, out_data;
  logic in_valid, in_ready, out_valid, out_ready;
  logic [1:0] occupancy, high_water;
  logic [31:0] full_cycles;
  market_data_fifo #(.WIDTH(8), .DEPTH(3)) dut(
    .clk, .rst_n, .in_data, .in_valid, .in_ready,
    .out_data, .out_valid, .out_ready, .occupancy,
    .high_water_mark(high_water), .full_cycles);

  task push(input [7:0] v);
    begin
      @(negedge clk); in_data=v; in_valid=1;
      while (!in_ready) @(negedge clk);
      @(negedge clk); in_valid=0;
    end
  endtask
  task pop_check(input [7:0] v);
    begin
      @(negedge clk); out_ready=1;
      while (!out_valid) @(negedge clk);
      if (out_data !== v) $fatal(1,"FIFO expected %0d got %0d",v,out_data);
      @(negedge clk); out_ready=0;
    end
  endtask

  initial begin
    in_valid=0; out_ready=0; in_data=0;
    repeat(3) @(posedge clk); @(negedge clk); rst_n=1;
    push(8'h11); push(8'h22); push(8'h33);
    if (in_ready || occupancy != 3 || high_water != 3) $fatal(1,"full/high-water failure");
    pop_check(8'h11); push(8'h44);
    pop_check(8'h22); pop_check(8'h33); pop_check(8'h44);
    if (out_valid || occupancy != 0) $fatal(1,"empty failure");
    // Simultaneous pop/push must preserve occupancy and order.
    push(8'haa);
    @(negedge clk); in_data=8'hbb; in_valid=1; out_ready=1;
    if (!in_ready || !out_valid || out_data!==8'haa) $fatal(1,"simultaneous setup");
    @(negedge clk); in_valid=0; out_ready=0;
    pop_check(8'hbb);
    $display("TEST_PASS tb_market_data_fifo high_water=%0d",high_water);
    $finish;
  end
  initial begin repeat(1000) @(posedge clk); $fatal(1,"watchdog"); end
endmodule
