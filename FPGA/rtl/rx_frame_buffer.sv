`timescale 1ns/1ps
module rx_frame_buffer #(
  parameter int unsigned MAX_FRAME_BYTES = 1514
) (
  input  logic         clk,
  input  logic         rst_n,
  input  logic [63:0]  mac_rx_tdata,
  input  logic         mac_rx_tvalid,
  output logic         mac_rx_tready,
  input  logic [7:0]   mac_rx_tkeep,
  input  logic         mac_rx_tlast,
  input  logic         mac_rx_tuser,
  output logic         frame_valid,
  input  logic         frame_release,
  output logic [15:0]  frame_len,
  output logic         frame_bad,
  output logic [335:0] header_bytes,
  input  logic [15:0]  read_addr,
  output logic [63:0]  read_data
);
  localparam int unsigned WORDS = (MAX_FRAME_BYTES + 7) / 8;
  localparam int ADDR_W = $clog2(WORDS);
  logic [15:0] byte_count;
  logic capture_bad, in_frame;
  logic [3:0] nbytes;
  logic [16:0] next_count;
  logic bad_now, capture_write;
  logic [7:0] bank_data [0:7];

  function automatic logic [3:0] keep_bytes(input logic [7:0] keep);
    case (keep)
      8'h01: keep_bytes = 1; 8'h03: keep_bytes = 2;
      8'h07: keep_bytes = 3; 8'h0f: keep_bytes = 4;
      8'h1f: keep_bytes = 5; 8'h3f: keep_bytes = 6;
      8'h7f: keep_bytes = 7; 8'hff: keep_bytes = 8;
      default: keep_bytes = 0;
    endcase
  endfunction

  assign mac_rx_tready = !frame_valid;
  assign nbytes = keep_bytes(mac_rx_tkeep);
  assign next_count = {1'b0, byte_count} + {13'd0, nbytes};
  assign bad_now = capture_bad || mac_rx_tuser || (nbytes == 0) ||
                   (!mac_rx_tlast && mac_rx_tkeep != 8'hff) ||
                   (next_count > MAX_FRAME_BYTES);
  assign capture_write = rst_n && mac_rx_tvalid && mac_rx_tready && !bad_now;

  // Good nonfinal beats are full, so each lane always writes its own bank.
  // An unaligned read uses the current or next word in each bank, then rotates.
  for (genvar bank = 0; bank < 8; bank++) begin : g_bank
    localparam logic [2:0] LANE = 3'(bank);
    logic [7:0] mem [0:WORDS-1];
    logic [13:0] read_word;
    assign read_word = {1'b0, read_addr[15:3]} +
                       {13'd0, (LANE < read_addr[2:0])};
    always_ff @(posedge clk)
      if (capture_write && nbytes > {1'b0, LANE})
        mem[byte_count[3 +: ADDR_W]] <= mac_rx_tdata[bank*8 +: 8];
    assign bank_data[bank] = (read_word < WORDS) ? mem[read_word[ADDR_W-1:0]] : 8'h00;
  end

  always_comb begin
    for (int unsigned i = 0; i < 8; i++)
      read_data[i*8 +: 8] = bank_data[3'(read_addr[2:0] + i[2:0])];
  end

  always_ff @(posedge clk) begin : capture
    if (!rst_n) begin
      frame_valid <= 1'b0;
      frame_len <= '0;
      frame_bad <= 1'b0;
      header_bytes <= '0;
      byte_count <= '0;
      capture_bad <= 1'b0;
      in_frame <= 1'b0;
    end else begin
      if (frame_release) begin
        frame_valid <= 1'b0;
        frame_len <= '0;
        frame_bad <= 1'b0;
        byte_count <= '0;
        capture_bad <= 1'b0;
        in_frame <= 1'b0;
      end

      if (mac_rx_tvalid && mac_rx_tready) begin
        if (!in_frame)
          header_bytes <= '0;
        if (!bad_now) begin
          case (byte_count)
            0:  header_bytes[0   +: 64] <= mac_rx_tdata;
            8:  header_bytes[64  +: 64] <= mac_rx_tdata;
            16: header_bytes[128 +: 64] <= mac_rx_tdata;
            24: header_bytes[192 +: 64] <= mac_rx_tdata;
            32: header_bytes[256 +: 64] <= mac_rx_tdata;
            40: header_bytes[320 +: 16] <= mac_rx_tdata[15:0];
            default: ;
          endcase
        end

        if (!bad_now)
          byte_count <= next_count[15:0];
        capture_bad <= bad_now;
        in_frame <= !mac_rx_tlast;
        if (mac_rx_tlast) begin
          frame_len <= next_count[15:0];
          frame_bad <= bad_now || (next_count < 60) || (next_count > MAX_FRAME_BYTES);
          frame_valid <= 1'b1;
        end
      end
    end
  end
endmodule
