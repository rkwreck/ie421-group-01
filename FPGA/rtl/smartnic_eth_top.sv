`timescale 1ns/1ps
// SmartNIC processing top with the transmit-path framer attached:
// CME UDP payload in -> ... -> UDP datagram -> Ethernet II/IPv4 frame out.
// The output stream feeds a MAC, which adds preamble/SFD and FCS.
module smartnic_eth_top #(
  parameter bit USE_REAL_CORE = 1,
  parameter int FIFO_DEPTH = 64,
  parameter int MAX_UDP_PAYLOAD_BYTES = 1472,
  parameter logic [7:0] IP_TTL = 8'd64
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
  input  logic [47:0] cfg_src_mac,
  input  logic [47:0] cfg_dst_mac,
  output logic [63:0] eth_tdata,
  output logic eth_tvalid,
  input  logic eth_tready,
  output logic eth_tlast,
  output logic [7:0] eth_tkeep,
  output logic [31:0] eth_frames_sent,
  output logic [31:0] eth_length_error_count,
  output logic [31:0] eth_dropped_frames,
  output logic eth_framer_busy
);
  logic [63:0] udp_tdata;
  logic udp_tvalid, udp_tready, udp_tlast;
  logic [7:0] udp_tkeep;
  logic udp_meta_valid, udp_meta_ready;
  logic [31:0] udp_src_ip, udp_dst_ip;
  logic [15:0] udp_len;

  smartnic_processing_top #(
    .USE_REAL_CORE(USE_REAL_CORE), .FIFO_DEPTH(FIFO_DEPTH),
    .MAX_UDP_PAYLOAD_BYTES(MAX_UDP_PAYLOAD_BYTES)
  ) processing (
    .clk, .rst_n,
    .rx_tdata, .rx_tvalid, .rx_tready, .rx_tlast, .rx_tkeep,
    .rx_meta_valid, .rx_meta_ready, .rx_src_ip, .rx_dst_ip, .rx_src_port, .rx_dst_port,
    .rx_payload_len,
    .cfg_reply_src_ip, .cfg_reply_dst_ip, .cfg_reply_src_port, .cfg_reply_dst_port,
    .tx_tdata(udp_tdata), .tx_tvalid(udp_tvalid), .tx_tready(udp_tready),
    .tx_tlast(udp_tlast), .tx_tkeep(udp_tkeep),
    .tx_meta_valid(udp_meta_valid), .tx_meta_ready(udp_meta_ready),
    .tx_src_ip(udp_src_ip), .tx_dst_ip(udp_dst_ip), .tx_udp_len(udp_len)
  );

  eth_ipv4_tx_framer #(.IP_TTL(IP_TTL)) framer (
    .clk, .rst_n, .cfg_src_mac, .cfg_dst_mac,
    .s_meta_valid(udp_meta_valid), .s_meta_ready(udp_meta_ready),
    .s_src_ip(udp_src_ip), .s_dst_ip(udp_dst_ip), .s_udp_len(udp_len),
    .s_tdata(udp_tdata), .s_tvalid(udp_tvalid), .s_tready(udp_tready),
    .s_tlast(udp_tlast), .s_tkeep(udp_tkeep),
    .m_tdata(eth_tdata), .m_tvalid(eth_tvalid), .m_tready(eth_tready),
    .m_tlast(eth_tlast), .m_tkeep(eth_tkeep),
    .frames_sent(eth_frames_sent), .length_error_count(eth_length_error_count),
    .dropped_frames(eth_dropped_frames), .busy(eth_framer_busy)
  );
endmodule
