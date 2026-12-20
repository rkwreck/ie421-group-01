`timescale 1ns/1ps
module udp_parser (
  input  logic [335:0] header_bytes,
  input  logic         ipv4_valid,
  input  logic [15:0]  ip_total_len,
  input  logic         checksum_ok,
  output logic         udp_header_valid,
  output logic         udp_valid,
  output logic [15:0]  src_port,
  output logic [15:0]  dst_port,
  output logic [15:0]  udp_len,
  output logic [15:0]  udp_checksum,
  output logic [15:0]  payload_len
);
  function automatic [7:0] byte_at(input integer idx);
    byte_at = header_bytes[idx*8 +: 8];
  endfunction

  always_comb begin
    src_port = {byte_at(34), byte_at(35)};
    dst_port = {byte_at(36), byte_at(37)};
    udp_len = {byte_at(38), byte_at(39)};
    udp_checksum = {byte_at(40), byte_at(41)};
    payload_len = (udp_len >= 8) ? udp_len - 16'd8 : 16'd0;
    udp_header_valid = ipv4_valid && udp_len > 8 &&
                       udp_len == (ip_total_len - 16'd20);
    udp_valid = udp_header_valid &&
                (udp_checksum == 0 || checksum_ok);
  end
endmodule
