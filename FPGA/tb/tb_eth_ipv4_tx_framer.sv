`timescale 1ns/1ps
// Self-checking framer test.
// Phase 1: every golden case from generate_assets.py (exact frame bytes, keep,
//          last) with randomized source gaps, sink backpressure, and metadata
//          arriving before or after payload is offered.
// Phase 1b: full-throughput frame must stream one beat per cycle.
// Phase 2: directed length errors and invalid lengths, then recovery.
// Phase 3: header-field coverage: all-ones addresses that force the IPv4
//          checksum's second carry fold, and inputs changed right after the
//          metadata handshake (fields must be sampled per frame).
// Every frame outside phase 1 is checked against check_header(), an
// independent header reference model, plus its expected payload/padding.
module tb_eth_ipv4_tx_framer;
  logic clk = 0, rst_n = 0;
  always #5 clk = ~clk;

  logic [47:0] cfg_src_mac = 48'h02_00_00_00_00_01;
  logic [47:0] cfg_dst_mac = 48'h02_00_00_00_00_02;
  logic s_meta_valid, s_meta_ready;
  logic [31:0] s_src_ip, s_dst_ip;
  logic [15:0] s_udp_len;
  logic [63:0] s_tdata;
  logic s_tvalid, s_tready, s_tlast;
  logic [7:0] s_tkeep;
  logic [63:0] m_tdata;
  logic m_tvalid, m_tready, m_tlast;
  logic [7:0] m_tkeep;
  logic [31:0] frames_sent, length_error_count, dropped_frames;
  logic busy;

  eth_ipv4_tx_framer dut(.*);

  localparam int MAXB = 4096;
  localparam int MAXC = 64;
  localparam logic [31:0] SRC_IP = 32'hc000020a, DST_IP = 32'hc6336414;
  localparam logic [47:0] SRC_MAC = 48'h02_00_00_00_00_01, DST_MAC = 48'h02_00_00_00_00_02;
  logic [7:0] in_bytes [0:MAXB-1];
  logic [7:0] out_bytes [0:MAXB-1];
  logic [15:0] in_lens [0:MAXC-1];
  logic [15:0] out_lens [0:MAXC-1];
  int ncases;
  int in_off [0:MAXC-1];
  int out_off [0:MAXC-1];

  // Sink state
  int phase = 1;
  int frames_rx = 0;
  int rx_count = 0;           // bytes in the frame being received
  logic [7:0] rx_buf [0:MAXB-1];
  int last_rx_len = 0;
  int frame_gaps = 0, last_gaps = 0;  // idle cycles inside a frame
  int sink_ready_pct = 70;

  // AXI-stream stability bookkeeping on the master side
  logic stall_prev = 0;
  logic [63:0] data_prev; logic [7:0] keep_prev; logic last_prev;

  always @(negedge clk) m_tready <= ($urandom_range(99) < sink_ready_pct);

  always @(posedge clk) begin
    if (rst_n) begin
      if (stall_prev) begin
        if (!m_tvalid || m_tdata !== data_prev || m_tkeep !== keep_prev || m_tlast !== last_prev)
          $fatal(1, "AXIS output changed while stalled (frame %0d byte %0d)", frames_rx, rx_count);
      end
      stall_prev <= m_tvalid && !m_tready;
      data_prev <= m_tdata; keep_prev <= m_tkeep; last_prev <= m_tlast;

      if (m_tvalid && m_tready) begin
        if (rx_count == 0) frame_gaps = 0;
        if (!m_tlast && m_tkeep !== 8'hff) $fatal(1, "non-final beat keep %02x", m_tkeep);
        for (int lane = 0; lane < 8; lane = lane + 1) begin
          if (lane > 0 && m_tkeep[lane] && !m_tkeep[lane-1]) $fatal(1, "non-contiguous keep %02x", m_tkeep);
          if (m_tkeep[lane]) begin
            rx_buf[rx_count] = m_tdata[lane*8 +: 8];
            rx_count = rx_count + 1;
          end
        end
        if (m_tlast) begin
          if (phase == 1) begin
            if (frames_rx >= ncases) $fatal(1, "unexpected extra frame");
            if (rx_count != out_lens[frames_rx])
              $fatal(1, "case %0d length expected %0d got %0d", frames_rx, out_lens[frames_rx], rx_count);
            for (int i = 0; i < rx_count; i = i + 1)
              if (rx_buf[i] !== out_bytes[out_off[frames_rx] + i])
                $fatal(1, "case %0d byte %0d expected %02x got %02x",
                       frames_rx, i, out_bytes[out_off[frames_rx] + i], rx_buf[i]);
          end
          last_rx_len = rx_count;
          last_gaps = frame_gaps;
          frames_rx = frames_rx + 1;
          rx_count = 0;
        end
      end else if (rx_count != 0) begin
        frame_gaps = frame_gaps + 1;
      end
    end
  end

  // Independent reference for the 34 header bytes of the last received frame.
  // Returns 1 if computing this header's checksum needed a second carry fold.
  function automatic int check_header(input int udp_len, input int id,
                                      input logic [31:0] sip, input logic [31:0] dip,
                                      input logic [47:0] smac, input logic [47:0] dmac,
                                      input string tag);
    logic [7:0] h [0:33];
    logic [15:0] total, ident, csum;
    int unsigned sum, folds;
    total = udp_len[15:0] + 16'd20;
    ident = id[15:0];
    for (int i = 0; i < 6; i = i + 1) begin
      h[i] = dmac[(5-i)*8 +: 8];
      h[6 + i] = smac[(5-i)*8 +: 8];
    end
    h[12] = 8'h08; h[13] = 8'h00; h[14] = 8'h45; h[15] = 8'h00;
    h[16] = total[15:8]; h[17] = total[7:0]; h[18] = ident[15:8]; h[19] = ident[7:0];
    h[20] = 8'h40; h[21] = 8'h00; h[22] = 8'd64; h[23] = 8'h11; h[24] = 8'h00; h[25] = 8'h00;
    for (int i = 0; i < 4; i = i + 1) begin
      h[26 + i] = sip[(3-i)*8 +: 8];
      h[30 + i] = dip[(3-i)*8 +: 8];
    end
    sum = 0;
    for (int i = 14; i < 34; i = i + 2) sum = sum + {h[i], h[i+1]};
    folds = 0;
    while (sum >> 16) begin sum = (sum & 32'hffff) + (sum >> 16); folds = folds + 1; end
    csum = ~sum[15:0];
    h[24] = csum[15:8]; h[25] = csum[7:0];
    for (int i = 0; i < 34; i = i + 1)
      if (rx_buf[i] !== h[i]) $fatal(1, "%s: header byte %0d expected %02x got %02x", tag, i, h[i], rx_buf[i]);
    return (folds > 1);
  endfunction

  // ---------------- source side ----------------
  // With scramble set, every field the framer must sample is changed right
  // after the handshake, so a framer that reads them later builds a bad header.
  task automatic drive_meta(input int udp_len, input logic scramble = 1'b0);
    @(negedge clk);
    s_meta_valid = 1; s_udp_len = udp_len[15:0];
    @(posedge clk); while (!s_meta_ready) @(posedge clk);
    @(negedge clk); s_meta_valid = 0;
    if (scramble) begin
      s_src_ip = $urandom; s_dst_ip = $urandom; s_udp_len = $urandom;
      cfg_src_mac = {$urandom, $urandom}; cfg_dst_mac = {$urandom, $urandom};
    end
  endtask

  // Send nbytes from in_bytes[off]; optionally force the final keep value.
  task automatic drive_data(input int off, input int nbytes, input int gap_pct,
                            input logic force_keep, input logic [7:0] forced_keep);
    int beats;
    beats = (nbytes + 7) / 8;
    for (int b = 0; b < beats; b = b + 1) begin
      while ($urandom_range(99) < gap_pct) begin @(negedge clk); s_tvalid = 0; end
      @(negedge clk);
      s_tvalid = 1;
      s_tlast = (b == beats - 1);
      s_tdata = {8{8'hxx}};
      s_tkeep = 8'h00;
      for (int lane = 0; lane < 8; lane = lane + 1)
        if (b * 8 + lane < nbytes) begin
          s_tdata[lane*8 +: 8] = in_bytes[off + b * 8 + lane];
          s_tkeep[lane] = 1'b1;
        end
      if (s_tlast && force_keep) s_tkeep = forced_keep;
      @(posedge clk); while (!s_tready) @(posedge clk);
    end
    @(negedge clk); s_tvalid = 0; s_tlast = 0;
  endtask

  task automatic wait_frames(input int n);
    int guard;
    guard = 0;
    while (frames_rx < n) begin
      @(posedge clk);
      guard = guard + 1;
      if (guard > 20000) $fatal(1, "timeout waiting for frame %0d", n);
    end
  endtask

  // Payload bytes 34.. must equal in_bytes[off..off+n-1].
  task automatic check_payload(input int off, input int n, input string tag);
    for (int i = 0; i < n; i = i + 1)
      if (rx_buf[34 + i] !== in_bytes[off + i]) $fatal(1, "%s: payload byte %0d", tag, i);
  endtask

  task automatic check_zero(input int from, input int to, input string tag);
    for (int i = from; i < to; i = i + 1)
      if (rx_buf[i] !== 8'h00) $fatal(1, "%s: byte %0d not zero", tag, i);
  endtask

  int fd, rc;
  int err0, drop0, fr0, next_id, tcase, double_folds;
  logic [31:0] partial;

  initial begin
    s_meta_valid = 0; s_tvalid = 0; s_tlast = 0; s_tkeep = 0; s_tdata = 0;
    s_udp_len = 0;
    s_src_ip = SRC_IP; s_dst_ip = DST_IP;
    $readmemh("fixtures/generated/eth_in.mem", in_bytes);
    $readmemh("fixtures/generated/eth_out.mem", out_bytes);
    $readmemh("fixtures/generated/eth_in_lens.mem", in_lens);
    $readmemh("fixtures/generated/eth_out_lens.mem", out_lens);
    fd = $fopen("fixtures/generated/eth_case_count.txt", "r");
    if (fd == 0) $fatal(1, "missing eth_case_count.txt");
    rc = $fscanf(fd, "%d", ncases);
    $fclose(fd);
    if (rc != 1 || ncases < 3 || ncases > MAXC) $fatal(1, "bad case count");
    in_off[0] = 0; out_off[0] = 0;
    for (int c = 1; c < ncases; c = c + 1) begin
      in_off[c] = in_off[c-1] + in_lens[c-1];
      out_off[c] = out_off[c-1] + out_lens[c-1];
    end

    repeat (3) @(posedge clk); @(negedge clk); rst_n = 1;

    // Phase 1: independent metadata and payload processes, random timing.
    fork
      begin
        for (int c = 0; c < ncases; c = c + 1) begin
          repeat ($urandom_range(6)) @(negedge clk);
          drive_meta(in_lens[c]);
        end
      end
      begin
        for (int c = 0; c < ncases; c = c + 1) begin
          repeat ($urandom_range(6)) @(negedge clk);
          drive_data(in_off[c], in_lens[c], 25, 1'b0, 8'h00);
        end
      end
    join
    wait_frames(ncases);
    if (frames_sent != ncases || length_error_count != 0 || dropped_frames != 0)
      $fatal(1, "phase 1 counters sent=%0d err=%0d drop=%0d", frames_sent, length_error_count, dropped_frames);
    next_id = ncases;
    phase = 2;

    // Phase 1b: full-throughput sink and source (100-byte datagram case): exact
    // frame, and one beat per cycle from the first beat to the last.
    sink_ready_pct = 100;
    tcase = ncases - 2;
    fr0 = frames_rx;
    fork drive_meta(in_lens[tcase]); drive_data(in_off[tcase], in_lens[tcase], 0, 1'b0, 8'h00); join
    wait_frames(fr0 + 1);
    if (last_rx_len != in_lens[tcase] + 34) $fatal(1, "throughput: frame length %0d", last_rx_len);
    void'(check_header(in_lens[tcase], next_id, SRC_IP, DST_IP, SRC_MAC, DST_MAC, "throughput"));
    check_payload(in_off[tcase], in_lens[tcase], "throughput");
    if (last_gaps != 0) $fatal(1, "throughput: %0d idle cycles inside the frame", last_gaps);
    next_id = next_id + 1;
    sink_ready_pct = 70;

    // Phase 2: directed malformed input.
    err0 = length_error_count; drop0 = dropped_frames; fr0 = frames_rx;
    // (a) input shorter than s_udp_len: 24 bytes delivered, 40 declared
    fork drive_meta(40); drive_data(in_off[1], 24, 20, 1'b0, 8'h00); join
    wait_frames(fr0 + 1);
    if (last_rx_len != 74) $fatal(1, "short: frame length %0d", last_rx_len);
    void'(check_header(40, next_id, SRC_IP, DST_IP, SRC_MAC, DST_MAC, "short"));
    check_payload(in_off[1], 24, "short");
    check_zero(58, 74, "short");
    if (length_error_count != err0 + 1) $fatal(1, "short: error not counted");
    next_id = next_id + 1;

    // (b) input longer than s_udp_len: 61 bytes delivered, 24 declared
    fork drive_meta(24); drive_data(in_off[12], 61, 20, 1'b0, 8'h00); join
    wait_frames(fr0 + 2);
    if (last_rx_len != 60) $fatal(1, "long: frame length %0d", last_rx_len);
    void'(check_header(24, next_id, SRC_IP, DST_IP, SRC_MAC, DST_MAC, "long"));
    check_payload(in_off[12], 24, "long");
    check_zero(58, 60, "long");
    if (length_error_count != err0 + 2) $fatal(1, "long: error not counted");
    next_id = next_id + 1;

    // (c) last-beat keep disagrees with s_udp_len (23 declared, 24 kept)
    fork drive_meta(23); drive_data(in_off[0], 23, 0, 1'b1, 8'hff); join
    wait_frames(fr0 + 3);
    if (last_rx_len != 60) $fatal(1, "keep: frame length %0d", last_rx_len);
    void'(check_header(23, next_id, SRC_IP, DST_IP, SRC_MAC, DST_MAC, "keep"));
    check_payload(in_off[0], 23, "keep");
    check_zero(57, 60, "keep");
    if (length_error_count != err0 + 3) $fatal(1, "keep: error not counted");
    next_id = next_id + 1;

    // (d)/(e) invalid lengths are dropped with their payload, no frame emitted
    // and no IPv4 identification consumed
    fork drive_meta(4); drive_data(in_off[0], 4, 0, 1'b0, 8'h00); join
    fork drive_meta(1481); drive_data(in_off[ncases-1], 1480, 10, 1'b0, 8'h00); join
    repeat (50) @(posedge clk);
    if (frames_rx != fr0 + 3 || busy) $fatal(1, "invalid length produced a frame or hung");
    if (dropped_frames != drop0 + 2 || length_error_count != err0 + 3)
      $fatal(1, "drop counters drop=%0d err=%0d", dropped_frames, length_error_count);

    // (f) recovery: a clean BUY datagram frames exactly, with the next ID
    fork drive_meta(in_lens[0]); drive_data(in_off[0], in_lens[0], 0, 1'b0, 8'h00); join
    wait_frames(fr0 + 4);
    if (last_rx_len != 60) $fatal(1, "recovery length %0d", last_rx_len);
    void'(check_header(in_lens[0], next_id, SRC_IP, DST_IP, SRC_MAC, DST_MAC, "recovery"));
    for (int i = 34; i < 60; i = i + 1)
      if (rx_buf[i] !== out_bytes[i]) $fatal(1, "recovery: byte %0d differs from golden", i);
    if (length_error_count != err0 + 3) $fatal(1, "recovery counted an error");
    next_id = next_id + 1;

    // Phase 3: header-field coverage with per-frame sampling.
    double_folds = 0;
    for (int k = 0; k < 4; k = k + 1) begin
      logic [31:0] sip, dip; logic [47:0] smac, dmac; int len;
      len = (k % 2) ? 8 + k * 100 : in_lens[0];
      if (k < 2) begin
        // All-ones source, destination low half chosen so the 16-bit sum is
        // exactly 0xffff before the carry: the first fold yields 0x1xxxx.
        sip = 32'hffff_ffff;
        partial = 32'h4500 + (len + 20) + next_id + 32'h4000 + {16'd0, 8'd64, 8'h11} +
                  32'hffff + 32'hffff + 32'hffff;
        dip = {16'hffff, 16'hffff - partial[15:0]};
        smac = 48'hff_ff_ff_ff_ff_ff; dmac = 48'h00_00_00_00_00_00;
      end else begin
        sip = 32'h0a00_0001 + k; dip = 32'h0a00_00fe - k;
        smac = 48'h02_aa_bb_cc_dd_00 + k; dmac = 48'h02_11_22_33_44_00 + k;
      end
      s_src_ip = sip; s_dst_ip = dip; cfg_src_mac = smac; cfg_dst_mac = dmac;
      fr0 = frames_rx;
      fork drive_meta(len, 1'b1); drive_data(in_off[ncases-1], len, 15, 1'b0, 8'h00); join
      wait_frames(fr0 + 1);
      if (last_rx_len != (len + 34 < 60 ? 60 : len + 34)) $fatal(1, "phase 3 frame %0d length %0d", k, last_rx_len);
      double_folds = double_folds + check_header(len, next_id, sip, dip, smac, dmac, "phase 3");
      check_payload(in_off[ncases-1], len, "phase 3");
      next_id = next_id + 1;
    end
    if (double_folds != 2) $fatal(1, "phase 3 did not exercise the second checksum fold (%0d)", double_folds);
    if (length_error_count != err0 + 3 || dropped_frames != drop0 + 2) $fatal(1, "phase 3 counted an error");
    if (frames_sent != frames_rx) $fatal(1, "frames_sent=%0d but received %0d", frames_sent, frames_rx);

    $display("TEST_PASS tb_eth_ipv4_tx_framer cases=%0d frames=%0d length_errors=%0d dropped=%0d t=%0t",
             ncases, frames_rx, length_error_count, dropped_frames, $time);
    $finish;
  end

  initial begin repeat (200000) @(posedge clk); $fatal(1, "watchdog"); end
endmodule
