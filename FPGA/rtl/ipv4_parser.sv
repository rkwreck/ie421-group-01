`timescale 1ns/1ps
module ipv4_parser (
  input  logic [335:0] header_bytes,
  input  logic [15:0]  frame_len,
  input  logic         ethernet_valid,
  output logic         ipv4_valid,
  output logic [15:0]  ip_total_len,
  output logic [31:0]  src_ip,
  output logic [31:0]  dst_ip
);
  always_comb begin : parse_ip
    logic [31:0] checksum_sum;
    logic [31:0] fold_stage;
    logic [16:0] fold_final;
    logic [16:0] folded;
    logic [15:0] flags_fragment;
    logic [15:0] expected_frame_len;
    logic [7:0] version_ihl;
    checksum_sum = 32'd0 +
                   {header_bytes[14*8 +: 8], header_bytes[15*8 +: 8]} +
                   {header_bytes[16*8 +: 8], header_bytes[17*8 +: 8]} +
                   {header_bytes[18*8 +: 8], header_bytes[19*8 +: 8]} +
                   {header_bytes[20*8 +: 8], header_bytes[21*8 +: 8]} +
                   {header_bytes[22*8 +: 8], header_bytes[23*8 +: 8]} +
                   {header_bytes[24*8 +: 8], header_bytes[25*8 +: 8]} +
                   {header_bytes[26*8 +: 8], header_bytes[27*8 +: 8]} +
                   {header_bytes[28*8 +: 8], header_bytes[29*8 +: 8]} +
                   {header_bytes[30*8 +: 8], header_bytes[31*8 +: 8]} +
                   {header_bytes[32*8 +: 8], header_bytes[33*8 +: 8]};
    fold_stage = (checksum_sum & 32'hffff) + (checksum_sum >> 16);
    fold_final = {1'b0, fold_stage[15:0]} + {1'b0, fold_stage[31:16]};
    folded = {1'b0, fold_final[15:0]} + fold_final[16];

    ip_total_len = {header_bytes[16*8 +: 8], header_bytes[17*8 +: 8]};
    src_ip = {header_bytes[26*8 +: 8], header_bytes[27*8 +: 8],
              header_bytes[28*8 +: 8], header_bytes[29*8 +: 8]};
    dst_ip = {header_bytes[30*8 +: 8], header_bytes[31*8 +: 8],
              header_bytes[32*8 +: 8], header_bytes[33*8 +: 8]};
    flags_fragment = {header_bytes[20*8 +: 8], header_bytes[21*8 +: 8]};
    version_ihl = header_bytes[14*8 +: 8];
    expected_frame_len = (ip_total_len + 16'd14 < 16'd60) ?
                         16'd60 : ip_total_len + 16'd14;
    ipv4_valid = ethernet_valid && version_ihl[7:4] == 4 &&
                 version_ihl[3:0] == 5 && ip_total_len >= 28 &&
                 ip_total_len <= 1500 && frame_len == expected_frame_len &&
                 header_bytes[22*8 +: 8] != 0 &&
                 header_bytes[23*8 +: 8] == 8'd17 &&
                 (flags_fragment & 16'h8000) == 0 &&
                 (flags_fragment & 16'h3fff) == 0 && folded == 17'h0ffff;
  end
endmodule
