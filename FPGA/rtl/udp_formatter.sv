`timescale 1ns/1ps
module udp_formatter (
  input  logic clk,
  input  logic rst_n,
  input  logic start,
  output logic start_ready,
  input  logic [31:0] packet_seq,
  input  logic signed [31:0] security_id,
  input  logic [31:0] rpt_seq,
  input  logic [1:0] class_id,
  input  logic [31:0] cfg_reply_src_ip,
  input  logic [31:0] cfg_reply_dst_ip,
  input  logic [15:0] cfg_reply_src_port,
  input  logic [15:0] cfg_reply_dst_port,

  output logic [63:0] tx_tdata,
  output logic        tx_tvalid,
  input  logic        tx_tready,
  output logic        tx_tlast,
  output logic [7:0]  tx_tkeep,
  output logic        tx_meta_valid,
  input  logic        tx_meta_ready,
  output logic [31:0] tx_src_ip,
  output logic [31:0] tx_dst_ip,
  output logic [15:0] tx_udp_len,
  output logic [31:0] invalid_class_count,
  output logic busy
);
  logic [7:0] bytes [0:23];
  logic [1:0] beat_index;
  logic data_active;
  integer unsigned lane;

  assign start_ready = !busy;
  assign tx_tvalid = data_active;
  assign tx_tlast = data_active && (beat_index == 2);
  assign tx_tkeep = (tx_tlast && tx_udp_len == 16'd23) ? 8'h7f : 8'hff;

  always_comb begin
    tx_tdata = 64'd0;
    for (lane = 0; lane < 8; lane = lane + 1)
      tx_tdata[lane*8 +: 8] = bytes[beat_index*8 + lane];
  end

  always_ff @(posedge clk) begin : formatter_seq
    integer unsigned sum;
    integer unsigned j;
    integer unsigned udp_length;
    integer unsigned label_length;
    logic [15:0] checksum;
    if (!rst_n) begin
      tx_meta_valid <= 1'b0; data_active <= 1'b0; busy <= 1'b0;
      beat_index <= 0; tx_src_ip <= 0; tx_dst_ip <= 0; tx_udp_len <= 0;
      invalid_class_count <= 0;
    end else begin
      if (start && start_ready) begin
        if (class_id > 2) begin
          invalid_class_count <= invalid_class_count + 1'b1;
        end else begin
          label_length = (class_id == 0) ? 3 : 4;
          udp_length = 20 + label_length;
          bytes[0] = cfg_reply_src_port[15:8]; bytes[1] = cfg_reply_src_port[7:0];
          bytes[2] = cfg_reply_dst_port[15:8]; bytes[3] = cfg_reply_dst_port[7:0];
          bytes[4] = udp_length[15:8]; bytes[5] = udp_length[7:0];
          bytes[6] = 0; bytes[7] = 0;
          bytes[8] = packet_seq[31:24]; bytes[9] = packet_seq[23:16];
          bytes[10] = packet_seq[15:8]; bytes[11] = packet_seq[7:0];
          bytes[12] = security_id[31:24]; bytes[13] = security_id[23:16];
          bytes[14] = security_id[15:8]; bytes[15] = security_id[7:0];
          bytes[16] = rpt_seq[31:24]; bytes[17] = rpt_seq[23:16];
          bytes[18] = rpt_seq[15:8]; bytes[19] = rpt_seq[7:0];
          case (class_id)
            0: begin bytes[20]="B"; bytes[21]="U"; bytes[22]="Y"; bytes[23]=0; end
            1: begin bytes[20]="S"; bytes[21]="E"; bytes[22]="L"; bytes[23]="L"; end
            default: begin bytes[20]="H"; bytes[21]="O"; bytes[22]="L"; bytes[23]="D"; end
          endcase

          sum = {16'd0, cfg_reply_src_ip[31:16]} + {16'd0, cfg_reply_src_ip[15:0]} +
                {16'd0, cfg_reply_dst_ip[31:16]} + {16'd0, cfg_reply_dst_ip[15:0]} +
                32'h0000_0011 + udp_length;
          for (j = 0; j < 24; j = j + 2)
            if (j < udp_length)
              sum = sum + {bytes[j], ((j+1) < udp_length) ? bytes[j+1] : 8'h00};
          sum = (sum & 16'hffff) + (sum >> 16);
          sum = (sum & 16'hffff) + (sum >> 16);
          checksum = ~sum[15:0];
          if (checksum == 0) checksum = 16'hffff;
          bytes[6] = checksum[15:8]; bytes[7] = checksum[7:0];

          tx_src_ip <= cfg_reply_src_ip; tx_dst_ip <= cfg_reply_dst_ip;
          tx_udp_len <= udp_length[15:0];
          tx_meta_valid <= 1'b1; data_active <= 1'b0;
          beat_index <= 0; busy <= 1'b1;
        end
      end

      if (tx_meta_valid && tx_meta_ready) begin
        tx_meta_valid <= 1'b0;
        data_active <= 1'b1;
      end
      if (tx_tvalid && tx_tready) begin
        if (tx_tlast) begin
          data_active <= 1'b0;
          busy <= 1'b0;
        end else begin
          beat_index <= beat_index + 1'b1;
        end
      end
    end
  end
endmodule
