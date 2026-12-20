`timescale 1ns/1ps
package smartnic_pkg;
  localparam int PRICE_EXPONENT = -9;
  localparam logic [15:0] CME_SCHEMA_ID = 16'd1;
  localparam logic [15:0] CME_SCHEMA_VERSION = 16'd13;
  localparam logic [15:0] CME_TEMPLATE_BOOK = 16'd46;

  typedef struct packed {
    logic signed [63:0] price_mantissa;
    logic signed [31:0] quantity;
    logic signed [31:0] security_id;
    logic        [31:0] rpt_seq;
    logic signed [31:0] number_of_orders;
    logic         [7:0] price_level;
    logic         [7:0] update_action;
    logic         [7:0] entry_type;
    logic        [31:0] packet_seq;
    logic        [63:0] sending_time;
    logic        [31:0] rx_src_ip;
    logic        [31:0] rx_dst_ip;
    logic        [15:0] rx_src_port;
    logic        [15:0] rx_dst_port;
    logic        [63:0] ingress_cycle;
  } decoded_entry_t;

  localparam int DECODED_ENTRY_W = $bits(decoded_entry_t);
endpackage
