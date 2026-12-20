`timescale 1ns/1ps
module smartnic_rx_processing_top #(
  parameter bit USE_REAL_CORE = 1,
  parameter int FIFO_DEPTH = 64,
  parameter int MAX_UDP_PAYLOAD_BYTES = 1472
) (
  input  logic clk,
  input  logic rst_n,
  input  logic [63:0] mac_rx_tdata,
  input  logic mac_rx_tvalid,
  output logic mac_rx_tready,
  input  logic [7:0] mac_rx_tkeep,
  input  logic mac_rx_tlast,
  input  logic mac_rx_tuser,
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
  logic [63:0] rx_tdata;
  logic rx_tvalid, rx_tready, rx_tlast;
  logic [7:0] rx_tkeep;
  logic rx_meta_valid, rx_meta_ready;
  logic [31:0] rx_src_ip, rx_dst_ip;
  logic [15:0] rx_src_port, rx_dst_port, rx_payload_len;

  smartnic_rx_top #(.MAX_UDP_PAYLOAD_BYTES(MAX_UDP_PAYLOAD_BYTES)) rx (
    .clk, .rst_n, .mac_rx_tdata, .mac_rx_tvalid, .mac_rx_tready,
    .mac_rx_tkeep, .mac_rx_tlast, .mac_rx_tuser,
    .rx_tdata, .rx_tvalid, .rx_tready, .rx_tlast, .rx_tkeep,
    .rx_meta_valid, .rx_meta_ready, .rx_src_ip, .rx_dst_ip,
    .rx_src_port, .rx_dst_port, .rx_payload_len);

  smartnic_processing_top #(
    .USE_REAL_CORE(USE_REAL_CORE), .FIFO_DEPTH(FIFO_DEPTH),
    .MAX_UDP_PAYLOAD_BYTES(MAX_UDP_PAYLOAD_BYTES)) processing (
    .clk, .rst_n, .rx_tdata, .rx_tvalid, .rx_tready, .rx_tlast,
    .rx_tkeep, .rx_meta_valid, .rx_meta_ready, .rx_src_ip, .rx_dst_ip,
    .rx_src_port, .rx_dst_port, .rx_payload_len,
    .cfg_reply_src_ip, .cfg_reply_dst_ip, .cfg_reply_src_port,
    .cfg_reply_dst_port, .tx_tdata, .tx_tvalid, .tx_tready, .tx_tlast,
    .tx_tkeep, .tx_meta_valid, .tx_meta_ready, .tx_src_ip, .tx_dst_ip,
    .tx_udp_len);
endmodule
