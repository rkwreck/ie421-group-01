`timescale 1ns/1ps
module inference_scheduler #(
  parameter bit USE_REAL_CORE = 1
) (
  input  logic clk,
  input  logic rst_n,
  input  logic [smartnic_pkg::DECODED_ENTRY_W-1:0] entry_data,
  input  logic entry_valid,
  output logic entry_ready,
  input  logic [31:0] cfg_reply_src_ip,
  input  logic [31:0] cfg_reply_dst_ip,
  input  logic [15:0] cfg_reply_src_port,
  input  logic [15:0] cfg_reply_dst_port,
  output logic [63:0] tx_tdata,
  output logic tx_tvalid,
  input  logic tx_tready,
  output logic tx_tlast,
  output logic [7:0] tx_tkeep,
  output logic tx_meta_valid,
  input  logic tx_meta_ready,
  output logic [31:0] tx_src_ip,
  output logic [31:0] tx_dst_ip,
  output logic [15:0] tx_udp_len,
  output logic [31:0] responses_completed,
  output logic [31:0] invalid_model_tokens,
  output logic [31:0] last_core_cycles
);
  import smartnic_pkg::*;
  typedef enum logic [1:0] {Q_IDLE, Q_TOK_START, Q_RUN, Q_TX} qstate_t;
  qstate_t state;
  decoded_entry_t active_entry;

  logic tok_start, tok_start_ready, tok_valid, tok_ready, tok_last, tok_busy, tok_overflow;
  logic [8:0] tok_id, tok_count;
  logic model_valid, wrapper_in_ready, wrapper_out_ready, model_last, model_busy, context_error;
  logic [8:0] model_token;
  logic [31:0] core_cycles;
  logic [1:0] class_id;
  logic class_valid;
  logic fmt_start, fmt_ready, fmt_busy;
  logic fmt_seen_busy;
  logic [31:0] fmt_invalid;

  assign entry_ready = (state == Q_IDLE);
  assign tok_ready = (state == Q_RUN) && wrapper_in_ready;
  assign wrapper_out_ready = (state == Q_RUN) && (class_valid ? fmt_ready : 1'b1);

  restricted_tokenizer tokenizer (
    .clk, .rst_n, .start(tok_start), .start_ready(tok_start_ready),
    .price_mantissa(active_entry.price_mantissa), .quantity(active_entry.quantity),
    .entry_type(active_entry.entry_type), .price_level(active_entry.price_level),
    .update_action(active_entry.update_action), .number_of_orders(active_entry.number_of_orders),
    .token_out(tok_id), .token_out_valid(tok_valid), .token_out_ready(tok_ready),
    .token_out_last(tok_last), .token_count(tok_count), .busy(tok_busy),
    .overflow_error(tok_overflow));

  llm_stream_wrapper #(.USE_REAL_CORE(USE_REAL_CORE)) wrapper (
    .clk, .rst_n, .token_in(tok_id), .token_in_valid(tok_valid),
    .token_in_ready(wrapper_in_ready), .token_in_last(tok_last),
    .token_out(model_token), .token_out_valid(model_valid),
    .token_out_ready(wrapper_out_ready), .token_out_last(model_last),
    .busy(model_busy), .context_error(context_error), .core_cycles(core_cycles));

  restricted_detokenizer detokenizer (
    .token_id(model_token), .class_id(class_id), .valid(class_valid));

  udp_formatter formatter (
    .clk, .rst_n, .start(fmt_start), .start_ready(fmt_ready),
    .packet_seq(active_entry.packet_seq), .security_id(active_entry.security_id),
    .rpt_seq(active_entry.rpt_seq), .class_id(class_id),
    .cfg_reply_src_ip, .cfg_reply_dst_ip, .cfg_reply_src_port, .cfg_reply_dst_port,
    .tx_tdata, .tx_tvalid, .tx_tready, .tx_tlast, .tx_tkeep,
    .tx_meta_valid, .tx_meta_ready, .tx_src_ip, .tx_dst_ip, .tx_udp_len,
    .invalid_class_count(fmt_invalid), .busy(fmt_busy));

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      state <= Q_IDLE; tok_start <= 1'b0; fmt_start <= 1'b0;
      fmt_seen_busy <= 1'b0;
      active_entry <= '0; responses_completed <= 0;
      invalid_model_tokens <= 0; last_core_cycles <= 0;
    end else begin
      tok_start <= 1'b0;
      fmt_start <= 1'b0;
      case (state)
        Q_IDLE: if (entry_valid && entry_ready) begin
          active_entry <= entry_data;
          state <= Q_TOK_START;
        end
        Q_TOK_START: if (tok_start_ready) begin
          tok_start <= 1'b1;
          state <= Q_RUN;
        end
        Q_RUN: if (model_valid && wrapper_out_ready) begin
          last_core_cycles <= core_cycles;
          if (class_valid) begin
            fmt_start <= 1'b1;
            fmt_seen_busy <= 1'b0;
            state <= Q_TX;
          end else begin
            invalid_model_tokens <= invalid_model_tokens + 1'b1;
            state <= Q_IDLE;
          end
        end
        Q_TX: begin
          if (fmt_busy) fmt_seen_busy <= 1'b1;
          if (fmt_seen_busy && !fmt_busy && !tx_meta_valid && !tx_tvalid) begin
            responses_completed <= responses_completed + 1'b1;
            state <= Q_IDLE;
          end
        end
        default: state <= Q_IDLE;
      endcase
    end
  end
endmodule
