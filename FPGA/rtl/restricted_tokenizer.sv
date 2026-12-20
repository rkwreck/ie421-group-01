`timescale 1ns/1ps
module restricted_tokenizer #(
  parameter int MAX_TOKENS = 192
) (
  input  logic clk,
  input  logic rst_n,
  input  logic start,
  output logic start_ready,
  input  logic signed [63:0] price_mantissa,
  input  logic signed [31:0] quantity,
  input  logic [7:0] entry_type,
  input  logic [7:0] price_level,
  input  logic [7:0] update_action,
  input  logic signed [31:0] number_of_orders,
  output logic [8:0] token_out,
  output logic token_out_valid,
  input  logic token_out_ready,
  output logic token_out_last,
  output logic [8:0] token_count,
  output logic busy,
  output logic overflow_error
);
  logic [8:0] token_mem [0:MAX_TOKENS-1];
  logic [7:0] reversed_digits [0:19];
  integer build_len;
  integer read_index;

  task automatic append_byte(input logic [7:0] value);
    begin
      if (build_len < MAX_TOKENS) begin
        // tok512.bin IDs 3..258 are exact byte-fallback tokens 0x00..0xff.
        token_mem[build_len] = {1'b0, value} + 9'd3;
        build_len = build_len + 1;
      end else begin
        overflow_error = 1'b1;
      end
    end
  endtask

  task automatic append_literal(input logic [511:0] value, input integer count);
    integer j;
    begin
      for (j = 0; j < count; j = j + 1)
        append_byte(value[(count-1-j)*8 +: 8]);
    end
  endtask

  task automatic append_u64(input logic [63:0] value);
    logic [63:0] work;
    integer nd;
    integer j;
    begin
      work = value;
      nd = 0;
      for (j = 0; j < 20; j = j + 1) begin
        if ((work != 0) || (nd == 0)) begin
          reversed_digits[nd] = 8'h30 + (work % 10);
          work = work / 10;
          nd = nd + 1;
        end
      end
      for (j = 19; j >= 0; j = j - 1)
        if (j < nd) append_byte(reversed_digits[j]);
    end
  endtask

  task automatic append_i64(input logic signed [63:0] value);
    logic [63:0] magnitude;
    begin
      if (value[63]) begin
        append_byte("-");
        magnitude = (~value) + 1'b1;
      end else begin
        magnitude = value;
      end
      append_u64(magnitude);
    end
  endtask

  assign start_ready = !busy;
  assign token_out_valid = busy;
  assign token_out = token_mem[read_index];
  assign token_out_last = busy && (read_index == token_count-1);

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      busy <= 1'b0;
      overflow_error <= 1'b0;
      token_count <= '0;
      read_index <= 0;
    end else begin
      if (start && start_ready) begin
        build_len = 0;
        overflow_error = 1'b0;
        token_mem[build_len] = 9'd1; // BOS exactly once
        build_len = build_len + 1;
        append_literal("Classify A=BUY B=SELL C=HOLD;", 29);
        append_literal("P=", 2);
        append_i64(price_mantissa);
        append_literal("e-9;Q=", 6);
        append_i64({{32{quantity[31]}}, quantity});
        append_literal(";S=", 3);
        append_byte((entry_type == 8'h30) ? "B" : "O");
        append_literal(";L=", 3);
        append_u64({56'd0, price_level});
        append_literal(";X=", 3);
        case (update_action)
          8'd0: append_byte("N");
          8'd1: append_byte("C");
          default: append_byte("D");
        endcase
        append_literal(";O=", 3);
        append_i64({{32{number_of_orders[31]}}, number_of_orders});
        append_literal(";A=", 3);
        token_count <= build_len[8:0];
        read_index <= 0;
        busy <= !overflow_error;
      end else if (token_out_valid && token_out_ready) begin
        if (token_out_last) begin
          busy <= 1'b0;
        end else begin
          read_index <= read_index + 1;
        end
      end
    end
  end
endmodule
