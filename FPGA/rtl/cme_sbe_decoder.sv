`timescale 1ns/1ps
module cme_sbe_decoder #(
  parameter int MAX_UDP_PAYLOAD_BYTES = 1472
) (
  input  logic clk,
  input  logic rst_n,

  input  logic [63:0] rx_tdata,
  input  logic        rx_tvalid,
  output logic        rx_tready,
  input  logic        rx_tlast,
  input  logic [7:0]  rx_tkeep,

  input  logic        rx_meta_valid,
  output logic        rx_meta_ready,
  input  logic [31:0] rx_src_ip,
  input  logic [31:0] rx_dst_ip,
  input  logic [15:0] rx_src_port,
  input  logic [15:0] rx_dst_port,
  input  logic [15:0] rx_payload_len,

  output logic [smartnic_pkg::DECODED_ENTRY_W-1:0] entry_data,
  output logic        entry_valid,
  input  logic        entry_ready,

  output logic [31:0] packets_received,
  output logic [31:0] packets_valid,
  output logic [31:0] packets_malformed,
  output logic [31:0] entries_emitted,
  output logic [31:0] entries_unsupported
);
  import smartnic_pkg::*;

  typedef enum logic [3:0] {
    S_META, S_RX, S_DRAIN, S_VALIDATE, S_EMIT_MSG, S_EMIT_ENTRY, S_HOLD
  } state_t;
  state_t state;

  logic [7:0] payload [0:MAX_UDP_PAYLOAD_BYTES-1];
  logic [15:0] expected_len, byte_count, packet_len;
  logic packet_bad;
  logic [31:0] meta_src_ip, meta_dst_ip;
  logic [15:0] meta_src_port, meta_dst_port;
  logic [63:0] ingress_cycle, cycle_counter;
  integer unsigned cursor;
  integer unsigned emit_msg_end, emit_entry_base, emit_entry_stride;
  integer unsigned emit_entry_count, emit_entry_index;
  integer unsigned lane;

  function automatic integer keep_bytes(input logic [7:0] keep);
    case (keep)
      8'h01: keep_bytes = 1; 8'h03: keep_bytes = 2;
      8'h07: keep_bytes = 3; 8'h0f: keep_bytes = 4;
      8'h1f: keep_bytes = 5; 8'h3f: keep_bytes = 6;
      8'h7f: keep_bytes = 7; 8'hff: keep_bytes = 8;
      default: keep_bytes = 0;
    endcase
  endfunction

  function automatic [15:0] le16(input integer at);
    le16 = {payload[at+1], payload[at]};
  endfunction
  function automatic [31:0] le32(input integer at);
    le32 = {payload[at+3], payload[at+2], payload[at+1], payload[at]};
  endfunction
  function automatic [63:0] le64(input integer at);
    le64 = {payload[at+7], payload[at+6], payload[at+5], payload[at+4],
            payload[at+3], payload[at+2], payload[at+1], payload[at]};
  endfunction

  assign rx_meta_ready = (state == S_META);
  assign rx_tready = (state == S_RX) || (state == S_DRAIN);

  always_ff @(posedge clk) begin : decoder_seq
    integer unsigned nbytes;
    integer unsigned next_count;
    integer unsigned msg_size;
    integer unsigned msg_end;
    integer unsigned block_len;
    integer unsigned group_at;
    integer unsigned group_len;
    integer unsigned group_count;
    integer unsigned group_end;
    integer unsigned order_len;
    integer unsigned order_count;
    integer unsigned order_end;
    integer unsigned at;
    logic current_bad;
    decoded_entry_t rec;

    if (!rst_n) begin
      state <= S_META;
      expected_len <= '0; byte_count <= '0; packet_len <= '0;
      packet_bad <= 1'b0; entry_valid <= 1'b0; entry_data <= '0;
      packets_received <= '0; packets_valid <= '0;
      packets_malformed <= '0; entries_emitted <= '0;
      entries_unsupported <= '0; cycle_counter <= '0;
      cursor <= 0; emit_entry_index <= 0;
    end else begin
      cycle_counter <= cycle_counter + 1'b1;
      case (state)
        S_META: begin
          entry_valid <= 1'b0;
          if (rx_meta_valid) begin
            expected_len <= rx_payload_len;
            meta_src_ip <= rx_src_ip; meta_dst_ip <= rx_dst_ip;
            meta_src_port <= rx_src_port; meta_dst_port <= rx_dst_port;
            ingress_cycle <= cycle_counter;
            byte_count <= 0; packet_bad <= (rx_payload_len == 0);
            packets_received <= packets_received + 1'b1;
            state <= (rx_payload_len > MAX_UDP_PAYLOAD_BYTES) ? S_DRAIN : S_RX;
          end
        end

        S_RX: if (rx_tvalid) begin
          nbytes = keep_bytes(rx_tkeep);
          next_count = {16'd0, byte_count} + nbytes;
          current_bad = packet_bad || (nbytes == 0) || (!rx_tlast && rx_tkeep != 8'hff) ||
                        (next_count > MAX_UDP_PAYLOAD_BYTES);
          if (!current_bad)
            for (lane = 0; lane < 8; lane = lane + 1)
              if (lane < nbytes) payload[byte_count + lane] <= rx_tdata[lane*8 +: 8];
          byte_count <= next_count[15:0];
          packet_bad <= current_bad;
          if (rx_tlast) begin
            if (current_bad || next_count != expected_len || next_count < 12) begin
              packets_malformed <= packets_malformed + 1'b1;
              state <= S_META;
            end else begin
              packet_len <= next_count[15:0];
              cursor <= 12;
              state <= S_VALIDATE;
            end
          end else if (current_bad) begin
            state <= S_DRAIN;
          end
        end

        S_DRAIN: if (rx_tvalid && rx_tlast) begin
          packets_malformed <= packets_malformed + 1'b1;
          state <= S_META;
        end

        S_VALIDATE: begin
          if (cursor == packet_len) begin
            packets_valid <= packets_valid + 1'b1;
            cursor <= 12;
            state <= S_EMIT_MSG;
          end else if (cursor > packet_len || cursor + 10 > packet_len) begin
            packets_malformed <= packets_malformed + 1'b1;
            state <= S_META;
          end else begin
            msg_size = le16(cursor);
            block_len = le16(cursor + 2);
            msg_end = cursor + msg_size;
            if (msg_size < 10 || msg_end > packet_len) begin
              packets_malformed <= packets_malformed + 1'b1;
              state <= S_META;
            end else if (le16(cursor + 4) == CME_TEMPLATE_BOOK) begin
              group_at = cursor + 10 + block_len;
              if (le16(cursor + 6) != CME_SCHEMA_ID ||
                  le16(cursor + 8) != CME_SCHEMA_VERSION || block_len < 11 ||
                  group_at + 3 > msg_end) begin
                packets_malformed <= packets_malformed + 1'b1;
                state <= S_META;
              end else begin
                group_len = le16(group_at);
                group_count = payload[group_at + 2];
                group_end = group_at + 3 + group_len * group_count;
                if (group_len < 32 || group_end + 8 > msg_end) begin
                  packets_malformed <= packets_malformed + 1'b1;
                  state <= S_META;
                end else begin
                  order_len = le16(group_end);
                  order_count = payload[group_end + 7];
                  order_end = group_end + 8 + order_len * order_count;
                  if (order_len < 24 || order_end != msg_end) begin
                    packets_malformed <= packets_malformed + 1'b1;
                    state <= S_META;
                  end else begin
                    cursor <= msg_end;
                  end
                end
              end
            end else begin
              cursor <= msg_end;
            end
          end
        end

        S_EMIT_MSG: begin
          if (cursor == packet_len) begin
            state <= S_META;
          end else begin
            msg_size = le16(cursor);
            msg_end = cursor + msg_size;
            if (le16(cursor + 4) != CME_TEMPLATE_BOOK) begin
              cursor <= msg_end;
            end else begin
              block_len = le16(cursor + 2);
              group_at = cursor + 10 + block_len;
              emit_entry_stride <= le16(group_at);
              emit_entry_count <= payload[group_at + 2];
              emit_entry_base <= group_at + 3;
              emit_entry_index <= 0;
              emit_msg_end <= msg_end;
              cursor <= msg_end;
              state <= S_EMIT_ENTRY;
            end
          end
        end

        S_EMIT_ENTRY: begin
          if (emit_entry_index >= emit_entry_count) begin
            state <= S_EMIT_MSG;
          end else begin
            at = emit_entry_base + emit_entry_index * emit_entry_stride;
            if ((payload[at+26] == 8'h30 || payload[at+26] == 8'h31) &&
                payload[at+25] <= 8'd2 && payload[at+24] != 0 &&
                le64(at) != 64'h7fff_ffff_ffff_ffff &&
                le32(at+8) != 32'h7fff_ffff && le32(at+20) != 32'h7fff_ffff) begin
              rec = '0;
              rec.price_mantissa = le64(at);
              rec.quantity = le32(at+8);
              rec.security_id = le32(at+12);
              rec.rpt_seq = le32(at+16);
              rec.number_of_orders = le32(at+20);
              rec.price_level = payload[at+24];
              rec.update_action = payload[at+25];
              rec.entry_type = payload[at+26];
              rec.packet_seq = le32(0);
              rec.sending_time = le64(4);
              rec.rx_src_ip = meta_src_ip; rec.rx_dst_ip = meta_dst_ip;
              rec.rx_src_port = meta_src_port; rec.rx_dst_port = meta_dst_port;
              rec.ingress_cycle = ingress_cycle;
              entry_data <= rec;
              entry_valid <= 1'b1;
              state <= S_HOLD;
            end else begin
              entries_unsupported <= entries_unsupported + 1'b1;
              emit_entry_index <= emit_entry_index + 1;
            end
          end
        end

        S_HOLD: if (entry_valid && entry_ready) begin
          entry_valid <= 1'b0;
          entries_emitted <= entries_emitted + 1'b1;
          emit_entry_index <= emit_entry_index + 1;
          state <= S_EMIT_ENTRY;
        end

        default: state <= S_META;
      endcase
    end
  end
endmodule
