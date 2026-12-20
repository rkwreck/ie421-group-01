`timescale 1ns/1ps
module ethernet_parser (
  input  logic [335:0] header_bytes,
  input  logic [15:0]  frame_len,
  input  logic         frame_bad,
  output logic         ethernet_valid,
  output logic [15:0]  ethertype
);
  function automatic [7:0] byte_at(input integer idx);
    byte_at = header_bytes[idx*8 +: 8];
  endfunction

  always_comb begin
    ethertype = {byte_at(12), byte_at(13)};
    ethernet_valid = !frame_bad && frame_len >= 60 && frame_len <= 1514 &&
                     ethertype == 16'h0800;
  end
endmodule
