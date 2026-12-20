`timescale 1ns/1ps
// Transmit-path framer: prepends Ethernet II (14 B) and IPv4 (20 B, no options)
// headers to the RFC 768 UDP datagram emitted by udp_formatter.
//
// Input : 64-bit AXI-stream-style UDP datagram beats plus a metadata beat
//         (src/dst IPv4, UDP length). Metadata must be accepted before data,
//         matching udp_formatter. Lane 0 carries the first byte. Beats other
//         than the last must be full (packed stream).
// Output: 64-bit Ethernet frame beats (destination MAC first), zero-padded to
//         the 60-byte minimum. Preamble/SFD and FCS are left to the MAC.
//
// The IPv4 total length is committed from s_udp_len before payload arrives
// (cut-through, no frame buffer), so s_udp_len is authoritative:
//   * input shorter than s_udp_len: missing bytes are sent as zeros;
//   * input longer than s_udp_len : extra beats are drained and discarded;
//   * last-beat tkeep disagreeing with s_udp_len: bytes follow s_udp_len.
// Each such frame increments length_error_count once. A metadata beat with
// s_udp_len outside 8..1480 (1500-byte MTU) is dropped with its data and
// counted in dropped_frames. Every metadata beat, dropped or not, must be
// followed by exactly one payload packet (udp_formatter guarantees this);
// otherwise metadata and payload would stay paired one packet apart.
//
// Payload is combinationally forwarded (s_tready depends on m_tready) to avoid
// adding a cycle of latency; add an AXI-stream register slice downstream if
// timing closure needs it.
module eth_ipv4_tx_framer #(
  parameter logic [7:0] IP_TTL = 8'd64
) (
  input  logic        clk,
  input  logic        rst_n,
  input  logic [47:0] cfg_src_mac,
  input  logic [47:0] cfg_dst_mac,

  input  logic        s_meta_valid,
  output logic        s_meta_ready,
  input  logic [31:0] s_src_ip,
  input  logic [31:0] s_dst_ip,
  input  logic [15:0] s_udp_len,

  input  logic [63:0] s_tdata,
  input  logic        s_tvalid,
  output logic        s_tready,
  input  logic        s_tlast,
  input  logic [7:0]  s_tkeep,

  output logic [63:0] m_tdata,
  output logic        m_tvalid,
  input  logic        m_tready,
  output logic        m_tlast,
  output logic [7:0]  m_tkeep,

  output logic [31:0] frames_sent,
  output logic [31:0] length_error_count,
  output logic [31:0] dropped_frames,
  output logic        busy
);
  localparam int HDR_BYTES = 34;
  localparam int MIN_FRAME_BYTES = 60;
  localparam int MIN_UDP_BYTES = 8;
  localparam int MAX_UDP_BYTES = 1480;

  typedef enum logic [1:0] {S_IDLE, S_SEND, S_DRAIN} state_t;
  state_t state;

  logic [7:0]  hdr [0:HDR_BYTES-1];
  logic [15:0] ip_id;
  logic [15:0] udp_len_q;
  logic [7:0]  out_idx;       // current output beat
  logic [7:0]  last_out_idx;  // final output beat of this frame
  logic [7:0]  in_idx;        // input beats consumed so far
  logic [7:0]  last_in_idx;   // final input beat implied by udp_len_q
  logic [7:0]  last_in_keep;  // tkeep implied by udp_len_q on that beat
  logic [15:0] carry;         // input lanes 6..7 held for the next output beat
  logic        in_short;      // input tlast arrived before udp_len_q bytes
  logic        in_done;       // input tlast consumed for this frame
  logic        frame_err;

  logic need_in;
  logic [63:0] s_data_masked;
  logic in_last_beat, in_err_now;

  assign busy = (state != S_IDLE);
  assign s_meta_ready = (state == S_IDLE);

  // Output beat k >= 4 carries input beat k-4 in lanes 2..7, so payload beat
  // in_idx is needed exactly when out_idx == in_idx + 4.
  assign need_in = (state == S_SEND) && (out_idx >= 8'd4) && !in_short && !in_done &&
                   (in_idx <= last_in_idx);
  assign m_tvalid = (state == S_SEND) && (!need_in || s_tvalid);
  assign s_tready = (state == S_DRAIN) || (need_in && m_tready);
  assign m_tlast = (state == S_SEND) && (out_idx == last_out_idx);

  always_comb begin
    for (int lane = 0; lane < 8; lane = lane + 1)
      s_data_masked[lane*8 +: 8] = s_tkeep[lane] ? s_tdata[lane*8 +: 8] : 8'h00;
  end

  always_comb begin : output_mux
    int unsigned frame_byte, frame_len;
    frame_len = HDR_BYTES + int'(udp_len_q);
    if (frame_len < MIN_FRAME_BYTES) frame_len = MIN_FRAME_BYTES;
    m_tdata = 64'd0;
    m_tkeep = 8'h00;
    for (int lane = 0; lane < 8; lane = lane + 1) begin
      frame_byte = int'(out_idx) * 8 + lane;
      if (frame_byte < frame_len) m_tkeep[lane] = 1'b1;
      if (frame_byte < HDR_BYTES)
        m_tdata[lane*8 +: 8] = hdr[frame_byte];
      else if (frame_byte < HDR_BYTES + int'(udp_len_q)) begin
        if (lane < 2)
          m_tdata[lane*8 +: 8] = carry[lane*8 +: 8];
        else if (need_in)
          m_tdata[lane*8 +: 8] = s_data_masked[(lane-2)*8 +: 8];
      end
      // otherwise: Ethernet minimum-frame padding, already zero
    end
  end

  assign in_last_beat = (in_idx == last_in_idx);
  // Length disagreement detected on the payload beat being consumed now.
  assign in_err_now = (s_tlast && !in_last_beat) || (in_last_beat && s_tkeep != last_in_keep);

  always_ff @(posedge clk) begin : framer_seq
    logic [31:0] sum;
    logic [15:0] total_len, csum;
    int unsigned rem;
    if (!rst_n) begin
      state <= S_IDLE;
      ip_id <= 16'd0;
      udp_len_q <= 16'd0;
      out_idx <= 8'd0; last_out_idx <= 8'd0;
      in_idx <= 8'd0; last_in_idx <= 8'd0; last_in_keep <= 8'h00;
      carry <= 16'd0;
      in_short <= 1'b0; in_done <= 1'b0; frame_err <= 1'b0;
      frames_sent <= 32'd0; length_error_count <= 32'd0; dropped_frames <= 32'd0;
      for (int i = 0; i < HDR_BYTES; i = i + 1) hdr[i] <= 8'h00;
    end else begin
      case (state)
        S_IDLE: if (s_meta_valid) begin
          if (int'(s_udp_len) < MIN_UDP_BYTES || int'(s_udp_len) > MAX_UDP_BYTES) begin
            dropped_frames <= dropped_frames + 1'b1;
            state <= S_DRAIN;
          end else begin
            total_len = s_udp_len + 16'd20;
            sum = 32'h4500 + {16'd0, total_len} + {16'd0, ip_id} + 32'h4000 +
                  {16'd0, IP_TTL, 8'h11} +
                  {16'd0, s_src_ip[31:16]} + {16'd0, s_src_ip[15:0]} +
                  {16'd0, s_dst_ip[31:16]} + {16'd0, s_dst_ip[15:0]};
            sum = (sum & 32'hffff) + (sum >> 16);
            sum = (sum & 32'hffff) + (sum >> 16);
            csum = ~sum[15:0];
            // Ethernet II
            for (int i = 0; i < 6; i = i + 1) begin
              hdr[i]     <= cfg_dst_mac[(5-i)*8 +: 8];
              hdr[6 + i] <= cfg_src_mac[(5-i)*8 +: 8];
            end
            hdr[12] <= 8'h08; hdr[13] <= 8'h00;
            // IPv4: version 4, IHL 5, DSCP/ECN 0, DF set, protocol UDP
            hdr[14] <= 8'h45;            hdr[15] <= 8'h00;
            hdr[16] <= total_len[15:8];  hdr[17] <= total_len[7:0];
            hdr[18] <= ip_id[15:8];      hdr[19] <= ip_id[7:0];
            hdr[20] <= 8'h40;            hdr[21] <= 8'h00;
            hdr[22] <= IP_TTL;           hdr[23] <= 8'h11;
            hdr[24] <= csum[15:8];       hdr[25] <= csum[7:0];
            hdr[26] <= s_src_ip[31:24];  hdr[27] <= s_src_ip[23:16];
            hdr[28] <= s_src_ip[15:8];   hdr[29] <= s_src_ip[7:0];
            hdr[30] <= s_dst_ip[31:24];  hdr[31] <= s_dst_ip[23:16];
            hdr[32] <= s_dst_ip[15:8];   hdr[33] <= s_dst_ip[7:0];
            ip_id <= ip_id + 16'd1;

            udp_len_q <= s_udp_len;
            rem = (int'(s_udp_len) + HDR_BYTES < MIN_FRAME_BYTES) ?
                  MIN_FRAME_BYTES : int'(s_udp_len) + HDR_BYTES;
            last_out_idx <= 8'((rem - 1) / 8);
            last_in_idx <= 8'((int'(s_udp_len) - 1) / 8);
            rem = int'(s_udp_len) - 8 * ((int'(s_udp_len) - 1) / 8);  // 1..8 bytes
            last_in_keep <= 8'((9'd1 << rem) - 9'd1);
            out_idx <= 8'd0; in_idx <= 8'd0; carry <= 16'd0;
            in_short <= 1'b0; in_done <= 1'b0; frame_err <= 1'b0;
            state <= S_SEND;
          end
        end

        S_SEND: if (m_tvalid && m_tready) begin
          if (need_in) begin
            carry <= s_data_masked[63:48];
            in_idx <= in_idx + 8'd1;
            if (s_tlast) in_done <= 1'b1;
            if (s_tlast && !in_last_beat) in_short <= 1'b1;
            if (in_err_now) frame_err <= 1'b1;
          end else begin
            carry <= 16'd0;  // carried bytes are used once; zero-fill after input ends
          end
          if (m_tlast) begin
            frames_sent <= frames_sent + 1'b1;
            // Count once per frame: errors seen earlier, now, or input still open (too long).
            if (frame_err || (need_in && in_err_now) || !(in_done || (need_in && s_tlast)))
              length_error_count <= length_error_count + 1'b1;
            state <= (in_done || (need_in && s_tlast)) ? S_IDLE : S_DRAIN;
          end else begin
            out_idx <= out_idx + 8'd1;
          end
        end

        S_DRAIN: if (s_tvalid && s_tlast) state <= S_IDLE;

        default: state <= S_IDLE;
      endcase
    end
  end
endmodule
