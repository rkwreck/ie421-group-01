`timescale 1ns/1ps
module market_data_fifo #(
  parameter int WIDTH = 384,
  parameter int DEPTH = 64,
  parameter int COUNT_W = $clog2(DEPTH + 1),
  parameter int PTR_W = (DEPTH <= 1) ? 1 : $clog2(DEPTH)
) (
  input  logic                 clk,
  input  logic                 rst_n,
  input  logic [WIDTH-1:0]     in_data,
  input  logic                 in_valid,
  output logic                 in_ready,
  output logic [WIDTH-1:0]     out_data,
  output logic                 out_valid,
  input  logic                 out_ready,
  output logic [COUNT_W-1:0]   occupancy,
  output logic [COUNT_W-1:0]   high_water_mark,
  output logic [31:0]          full_cycles
);
  logic [WIDTH-1:0] mem [0:DEPTH-1];
  logic [PTR_W-1:0] rd_ptr, wr_ptr;
  wire push = in_valid && in_ready;
  wire pop  = out_valid && out_ready;

  assign in_ready = (occupancy < DEPTH);
  assign out_valid = (occupancy != 0);
  assign out_data = mem[rd_ptr];

  function automatic [PTR_W-1:0] bump(input [PTR_W-1:0] p);
    bump = (p == DEPTH-1) ? '0 : p + 1'b1;
  endfunction

  initial begin
    if (DEPTH < 1) $error("market_data_fifo DEPTH must be positive");
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      rd_ptr <= '0;
      wr_ptr <= '0;
      occupancy <= '0;
      high_water_mark <= '0;
      full_cycles <= '0;
    end else begin
      if (!in_ready) full_cycles <= full_cycles + 1'b1;
      if (push) begin
        mem[wr_ptr] <= in_data;
        wr_ptr <= bump(wr_ptr);
      end
      if (pop) rd_ptr <= bump(rd_ptr);
      case ({push, pop})
        2'b10: occupancy <= occupancy + 1'b1;
        2'b01: occupancy <= occupancy - 1'b1;
        default: occupancy <= occupancy;
      endcase
      if (push && !pop && (occupancy + 1'b1 > high_water_mark))
        high_water_mark <= occupancy + 1'b1;
    end
  end
endmodule
