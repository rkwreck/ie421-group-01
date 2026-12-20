`timescale 1ns/1ps
module tb_rx_parsers;
  logic [7:0] frames [0:59];
  logic [335:0] header_bytes;
  logic [335:0] valid_header;
  logic [15:0] frame_len;
  logic frame_bad, checksum_ok;
  logic ethernet_valid, ipv4_valid, udp_header_valid, udp_valid;
  logic [15:0] ethertype, ip_total_len, src_port, dst_port, udp_len;
  logic [15:0] udp_checksum, payload_len;
  logic [31:0] src_ip, dst_ip;

  ethernet_parser eth(.*);
  ipv4_parser ip(.*);
  udp_parser udp(.*);

  task load_header;
    begin
      for (integer i = 0; i < 42; i = i + 1)
        header_bytes[i*8 +: 8] = frames[i];
    end
  endtask

  initial begin
    $readmemh("fixtures/generated/rx_first_frame.mem", frames);
    frame_len = 60; frame_bad = 0; checksum_ok = 1; load_header(); valid_header=header_bytes; #1;
    if (!ethernet_valid || ethertype != 16'h0800) $fatal(1,"Ethernet parser valid case");
    if (!ipv4_valid || ip_total_len != 29 || src_ip != 32'hc0000201 || dst_ip != 32'he0000101)
      $fatal(1,"IPv4 parser valid case");
    if (!udp_header_valid || !udp_valid || src_port != 5000 || dst_port != 6000 ||
        udp_len != 9 || payload_len != 1) $fatal(1,"UDP parser valid case");

    checksum_ok = 0; #1;
    if (!udp_header_valid || udp_valid) $fatal(1,"UDP checksum gate failed header=%0b valid=%0b csum=%h ip=%0b eth=%0b type=%h vihl=%h ipcsum=%h",
      udp_header_valid,udp_valid,udp_checksum,ipv4_valid,ethernet_valid,ethertype,
      header_bytes[14*8+:8],{header_bytes[24*8+:8],header_bytes[25*8+:8]});
    header_bytes[40*8 +: 16] = 0; #1;
    if (!udp_valid) $fatal(1,"UDP zero checksum was not accepted");
    frame_len = 61; #1;
    if (!ethernet_valid || ipv4_valid) $fatal(1,"IPv4 parser accepted inconsistent length");
    frame_bad = 1; #1;
    if (ethernet_valid || ipv4_valid || udp_header_valid) $fatal(1,"bad frame leaked");
    $display("TEST_PASS tb_rx_parsers Ethernet/IPv4/UDP logical stages");
    $finish;
  end
endmodule
