`timescale 1ns/1ps
module llm_stream_wrapper #(
  parameter int MAX_TOKENS = 512,
  parameter bit USE_REAL_CORE = 1,
  parameter int MOCK_LATENCY = 8
) (
  input  logic clk,
  input  logic rst_n,
  input  logic [8:0] token_in,
  input  logic token_in_valid,
  output logic token_in_ready,
  input  logic token_in_last,
  output logic [8:0] token_out,
  output logic token_out_valid,
  input  logic token_out_ready,
  output logic token_out_last,
  output logic busy,
  output logic context_error,
  output logic [31:0] core_cycles
);
  typedef enum logic [2:0] {W_LOAD, W_RESET, W_START, W_WAIT, W_RESULT} state_t;
  state_t state;
  logic [8:0] tokens [0:MAX_TOKENS-1];
  logic [9:0] load_count;
  logic [8:0] position;
  logic core_reset_hold, core_start;
  logic core_busy, core_done;
  logic [8:0] core_token;
  logic [31:0] mock_count;

  assign token_in_ready = (state == W_LOAD) && (load_count < MAX_TOKENS);
  assign token_out_last = token_out_valid;
  assign busy = (state != W_LOAD) || (load_count != 0);

  generate
    if (USE_REAL_CORE) begin : g_real
      llm_top #(.CONSTRAINED(1)) core (
        .clk(clk), .rst((!rst_n) || core_reset_hold),
        .token_in(tokens[position]), .pos(position), .start(core_start),
        .busy(core_busy), .token_out(core_token), .done(core_done));
    end else begin : g_mock
      assign core_busy = (state == W_WAIT);
      assign core_done = (state == W_WAIT) && (mock_count == MOCK_LATENCY-1);
      assign core_token = (tokens[load_count-1] % 3 == 0) ? 9'd447 :
                          (tokens[load_count-1] % 3 == 1) ? 9'd445 : 9'd457;
    end
  endgenerate

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      state <= W_LOAD; load_count <= 0; position <= 0;
      core_reset_hold <= 1'b0; core_start <= 1'b0;
      token_out <= 0; token_out_valid <= 1'b0;
      context_error <= 1'b0; core_cycles <= 0; mock_count <= 0;
    end else begin
      core_start <= 1'b0;
      case (state)
        W_LOAD: begin
          token_out_valid <= 1'b0;
          if (token_in_valid && token_in_ready) begin
            tokens[load_count[8:0]] <= token_in;
            load_count <= load_count + 1'b1;
            if (token_in_last) begin
              position <= 0;
              core_cycles <= 0;
              core_reset_hold <= 1'b1;
              state <= W_RESET;
            end
          end else if (token_in_valid && !token_in_ready) begin
            context_error <= 1'b1;
          end
        end
        W_RESET: begin
          core_reset_hold <= 1'b0;
          state <= W_START;
        end
        W_START: begin
          core_start <= 1'b1;
          mock_count <= 0;
          state <= W_WAIT;
        end
        W_WAIT: begin
          core_cycles <= core_cycles + 1'b1;
          if (!USE_REAL_CORE) mock_count <= mock_count + 1'b1;
          if (core_done) begin
            if ({1'b0, position} + 1'b1 == load_count) begin
              token_out <= core_token;
              token_out_valid <= 1'b1;
              state <= W_RESULT;
            end else begin
              position <= position + 1'b1;
              state <= W_START;
            end
          end
        end
        W_RESULT: if (token_out_valid && token_out_ready) begin
          token_out_valid <= 1'b0;
          load_count <= 0;
          state <= W_LOAD;
        end
        default: state <= W_LOAD;
      endcase
    end
  end
endmodule
