`timescale 1ns/1ps
module smartnic_processing_top #(
  parameter bit USE_REAL_CORE = 1,
  parameter int FIFO_DEPTH = 64,
  parameter int MAX_UDP_PAYLOAD_BYTES = 1472
) (
  input  logic clk,
  input  logic rst_n,
  input  logic [63:0] rx_tdata,
  input  logic rx_tvalid,
  output logic rx_tready,
  input  logic rx_tlast,
  input  logic [7:0] rx_tkeep,
  input  logic rx_meta_valid,
  output logic rx_meta_ready,
  input  logic [31:0] rx_src_ip,
  input  logic [31:0] rx_dst_ip,
  input  logic [15:0] rx_src_port,
  input  logic [15:0] rx_dst_port,
  input  logic [15:0] rx_payload_len,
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
  output logic [15:0] tx_udp_len
);
  import smartnic_pkg::*;
  logic [DECODED_ENTRY_W-1:0] decoded_data, fifo_data;
  logic decoded_valid, decoded_ready, fifo_valid, fifo_ready;
  logic [$clog2(FIFO_DEPTH+1)-1:0] occupancy, high_water;
  logic [31:0] full_cycles;
  logic [31:0] unused0, unused1, unused2, unused3, unused4;

  cme_sbe_decoder #(.MAX_UDP_PAYLOAD_BYTES(MAX_UDP_PAYLOAD_BYTES)) decoder (
    .clk, .rst_n, .rx_tdata, .rx_tvalid, .rx_tready, .rx_tlast, .rx_tkeep,
    .rx_meta_valid, .rx_meta_ready, .rx_src_ip, .rx_dst_ip,
    .rx_src_port, .rx_dst_port, .rx_payload_len,
    .entry_data(decoded_data), .entry_valid(decoded_valid), .entry_ready(decoded_ready),
    .packets_received(unused0), .packets_valid(unused1), .packets_malformed(unused2),
    .entries_emitted(unused3), .entries_unsupported(unused4));

  market_data_fifo #(.WIDTH(DECODED_ENTRY_W), .DEPTH(FIFO_DEPTH)) fifo (
    .clk, .rst_n, .in_data(decoded_data), .in_valid(decoded_valid), .in_ready(decoded_ready),
    .out_data(fifo_data), .out_valid(fifo_valid), .out_ready(fifo_ready),
    .occupancy, .high_water_mark(high_water), .full_cycles);

  inference_scheduler #(.USE_REAL_CORE(USE_REAL_CORE)) scheduler (
    .clk, .rst_n, .entry_data(fifo_data), .entry_valid(fifo_valid), .entry_ready(fifo_ready),
    .cfg_reply_src_ip, .cfg_reply_dst_ip, .cfg_reply_src_port, .cfg_reply_dst_port,
    .tx_tdata, .tx_tvalid, .tx_tready, .tx_tlast, .tx_tkeep,
    .tx_meta_valid, .tx_meta_ready, .tx_src_ip, .tx_dst_ip, .tx_udp_len,
    .responses_completed(), .invalid_model_tokens(), .last_core_cycles());
endmodule
