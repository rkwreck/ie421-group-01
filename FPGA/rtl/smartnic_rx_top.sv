`timescale 1ns/1ps
module smartnic_rx_top #(
  parameter int MAX_FRAME_BYTES = 1514,
  parameter int MAX_UDP_PAYLOAD_BYTES = 1472
) (
  input  logic         clk,
  input  logic         rst_n,
  input  logic [63:0]  mac_rx_tdata,
  input  logic         mac_rx_tvalid,
  output logic         mac_rx_tready,
  input  logic [7:0]   mac_rx_tkeep,
  input  logic         mac_rx_tlast,
  input  logic         mac_rx_tuser,
  output logic [63:0]  rx_tdata,
  output logic         rx_tvalid,
  input  logic         rx_tready,
  output logic         rx_tlast,
  output logic [7:0]   rx_tkeep,
  output logic         rx_meta_valid,
  input  logic         rx_meta_ready,
  output logic [31:0]  rx_src_ip,
  output logic [31:0]  rx_dst_ip,
  output logic [15:0]  rx_src_port,
  output logic [15:0]  rx_dst_port,
  output logic [15:0]  rx_payload_len
);
  typedef enum logic [2:0] {S_WAIT, S_CSUM, S_CHECK, S_META, S_PAYLOAD,
                            S_RELEASE} state_t;
  state_t state;
  logic frame_valid, frame_release, frame_bad;
  logic [15:0] frame_len, read_addr;
  logic [63:0] read_data;
  logic [335:0] header_bytes;
  logic ethernet_valid, ipv4_valid, udp_header_valid;
  logic [15:0] ip_total_len, parsed_src_port, parsed_dst_port;
  logic [15:0] udp_len, udp_checksum, parsed_payload_len;
  logic [31:0] parsed_src_ip, parsed_dst_ip;
  logic checksum_ok;
  logic [34:0] checksum_sum;
  logic [15:0] checksum_index, emit_index;
  logic [7:0] checksum_high;

  function automatic [15:0] fold_checksum(input logic [34:0] value);
    logic [34:0] folded;
    begin
      folded = (value & 32'hffff) + (value >> 16);
      folded = (folded & 32'hffff) + (folded >> 16);
      folded = (folded & 32'hffff) + (folded >> 16);
      fold_checksum = folded[15:0];
    end
  endfunction

  function automatic [34:0] pseudo_header_sum(
    input logic [31:0] source_ip,
    input logic [31:0] destination_ip,
    input logic [15:0] length);
    logic [16:0] source_sum, destination_sum, protocol_length_sum;
    logic [17:0] address_sum;
    logic [18:0] total;
    begin
      source_sum = {1'b0, source_ip[31:16]} + {1'b0, source_ip[15:0]};
      destination_sum = {1'b0, destination_ip[31:16]} +
                        {1'b0, destination_ip[15:0]};
      protocol_length_sum = 17'h00011 + {1'b0, length};
      address_sum = {1'b0, source_sum} + {1'b0, destination_sum};
      total = {1'b0, address_sum} + {2'b0, protocol_length_sum};
      pseudo_header_sum = {16'd0, total};
    end
  endfunction

  function automatic [7:0] final_keep(input logic [15:0] count);
    case (count)
      1: final_keep = 8'h01; 2: final_keep = 8'h03;
      3: final_keep = 8'h07; 4: final_keep = 8'h0f;
      5: final_keep = 8'h1f; 6: final_keep = 8'h3f;
      7: final_keep = 8'h7f; default: final_keep = 8'hff;
    endcase
  endfunction

  rx_frame_buffer #(.MAX_FRAME_BYTES(MAX_FRAME_BYTES)) frame_store (
    .clk, .rst_n, .mac_rx_tdata, .mac_rx_tvalid, .mac_rx_tready,
    .mac_rx_tkeep, .mac_rx_tlast, .mac_rx_tuser, .frame_valid,
    .frame_release, .frame_len, .frame_bad, .header_bytes,
    .read_addr, .read_data);

  ethernet_parser eth (
    .header_bytes, .frame_len, .frame_bad, .ethernet_valid, .ethertype());
  ipv4_parser ip (
    .header_bytes, .frame_len, .ethernet_valid, .ipv4_valid,
    .ip_total_len, .src_ip(parsed_src_ip), .dst_ip(parsed_dst_ip));
  udp_parser udp (
    .header_bytes, .ipv4_valid, .ip_total_len, .checksum_ok,
    .udp_header_valid, .udp_valid(), .src_port(parsed_src_port),
    .dst_port(parsed_dst_port), .udp_len, .udp_checksum,
    .payload_len(parsed_payload_len));

  always_comb begin
    read_addr = 0;
    if (state == S_CSUM)
      read_addr = 16'd34 + checksum_index;
    else if (state == S_PAYLOAD)
      read_addr = 16'd42 + emit_index;

    rx_tvalid = (state == S_PAYLOAD);
    rx_tlast = (state == S_PAYLOAD) &&
               (emit_index + 16'd8 >= rx_payload_len);
    rx_tkeep = !rx_tvalid ? 8'h00 :
               rx_tlast ? final_keep(rx_payload_len - emit_index) : 8'hff;
    rx_tdata = '0;
    for (int lane = 0; lane < 8; lane++)
      if (rx_tkeep[lane])
        rx_tdata[lane*8 +: 8] = read_data[lane*8 +: 8];
    rx_meta_valid = (state == S_META);
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      state <= S_WAIT;
      frame_release <= 1'b0;
      checksum_ok <= 1'b0;
      checksum_sum <= '0;
      checksum_index <= '0;
      checksum_high <= '0;
      emit_index <= '0;
      rx_src_ip <= '0; rx_dst_ip <= '0;
      rx_src_port <= '0; rx_dst_port <= '0;
      rx_payload_len <= '0;
    end else begin
      frame_release <= 1'b0;
      case (state)
        S_WAIT: if (frame_valid) begin
          checksum_ok <= 1'b0;
          if (!udp_header_valid || parsed_payload_len > MAX_UDP_PAYLOAD_BYTES) begin
            frame_release <= 1'b1;
            state <= S_RELEASE;
          end else if (udp_checksum == 0) begin
            checksum_ok <= 1'b1;
            rx_src_ip <= parsed_src_ip; rx_dst_ip <= parsed_dst_ip;
            rx_src_port <= parsed_src_port; rx_dst_port <= parsed_dst_port;
            rx_payload_len <= parsed_payload_len;
            emit_index <= 0;
            state <= S_META;
          end else begin
            checksum_sum <= pseudo_header_sum(parsed_src_ip, parsed_dst_ip, udp_len);
            checksum_index <= 0;
            state <= S_CSUM;
          end
        end

        S_CSUM: begin
          if (checksum_index < udp_len) begin
            if (!checksum_index[0])
              checksum_high <= read_data[7:0];
            else
              checksum_sum <= checksum_sum + {19'd0, checksum_high, read_data[7:0]};
            checksum_index <= checksum_index + 1'b1;
          end else begin
            if (udp_len[0])
              checksum_sum <= checksum_sum + {19'd0, checksum_high, 8'h00};
            state <= S_CHECK;
          end
        end

        S_CHECK: begin
          checksum_ok <= (fold_checksum(checksum_sum) == 16'hffff);
          if (fold_checksum(checksum_sum) == 16'hffff) begin
            rx_src_ip <= parsed_src_ip; rx_dst_ip <= parsed_dst_ip;
            rx_src_port <= parsed_src_port; rx_dst_port <= parsed_dst_port;
            rx_payload_len <= parsed_payload_len;
            emit_index <= 0;
            state <= S_META;
          end else begin
            frame_release <= 1'b1;
            state <= S_RELEASE;
          end
        end

        S_META: if (rx_meta_valid && rx_meta_ready)
          state <= S_PAYLOAD;

        S_PAYLOAD: if (rx_tvalid && rx_tready) begin
          if (rx_tlast) begin
            frame_release <= 1'b1;
            state <= S_RELEASE;
          end else begin
            emit_index <= emit_index + 16'd8;
          end
        end

        S_RELEASE: begin
          if (!frame_valid)
            state <= S_WAIT;
        end

        default: state <= S_WAIT;
      endcase
    end
  end
endmodule
