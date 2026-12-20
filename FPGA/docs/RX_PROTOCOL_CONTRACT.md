# RX protocol and architecture contract

The implemented port widths, clock/reset and metadata order match the processing boundary. The wrapper shares the 1472-byte default payload limit with the CME decoder.

## 1. Scope and non-goals

Accept untagged Ethernet II MAC-client frames carrying nonfragmented IPv4 (IHL=5) and conventional UDP. Output only the UDP application payload and existing processing metadata. The CME decoder remains responsible for interpreting SBE and deciding whether a valid network payload contains supported market data. No physical PHY/PCS, actual MAC IP integration, RX clock-domain crossing, ARP/IGMP, VLAN, jumbo frames, IP options/reassembly, IPv6, UDP options, TX networking, TPU, or HBM changes. Do not claim a complete general-purpose IP host stack.

## 2. Source references

These are normative or vendor references for the supported behavior. Consult the precise relevant sections and record any local Ross documentation lookup; no need for a broad research pass.

- RFC 894, Ethernet encapsulation, EtherType 0x0800, 46-byte minimum Ethernet data field and 1500-byte max IP datagram; padding is outside IP length: https://www.rfc-editor.org/rfc/rfc894
- RFC 791, IPv4 header fields, IHL, total length, fragmentation and header checksum: https://www.rfc-editor.org/rfc/rfc791
- RFC 768, UDP header, length, pseudo-header, checksum and zero checksum semantics: https://www.rfc-editor.org/rfc/rfc768
- RFC 1122, IPv4/UDP host requirements including checksum verification: https://www.rfc-editor.org/rfc/rfc1122
- RFC 9868 section 7, distinct UDP options area when UDP length is shorter than IP transport payload. This project rejects that legal-but-unsupported extension deliberately: https://www.rfc-editor.org/rfc/rfc9868
- AMD PG210 10G/25G Ethernet subsystem, 64-bit RX interface and frame-error sideband: https://docs.amd.com/r/en-US/pg210-25g-ethernet/Receive-AXI4-Stream-Interface
- AMD PG210 normal receive behavior, no RX ready, lane 0 first, contiguous final byte enables: https://docs.amd.com/r/en-US/pg210-25g-ethernet/Normal-Frame-Reception
- AMD PG210 RX control/status, FCS removal configurable; consult installed-IP version through Ross if needed. The project's simulated MAC convention is explicit below, irrespective of IP version.

## 3. External ingress contract (proposed new interface)

Top: smartnic_rx_top, synthesizable. Suggested port prefix mac_rx_ (adapt naming to existing conventions without changing semantics).

| Signal | Direction relative to RX top | Width | Meaning |
|---|---|---:|---|
| clk | input | 1 | existing common project clock |
| rst_n | input | 1 | synchronous active-low reset (verify naming/edge) |
| mac_rx_tdata | input | 64 | first wire byte in bits [7:0] |
| mac_rx_tvalid | input | 1 | source data present |
| mac_rx_tready | output | 1 | able to accept beat |
| mac_rx_tkeep | input | 8 | bit k qualifies byte lane k |
| mac_rx_tlast | input | 1 | end of frame |
| mac_rx_tuser | input | 1 | frame bad/error; assert on final beat for MAC-like source, reject if asserted on any accepted beat |

Transfers happen on rising clock edges with valid && ready. Source holds all beat signals stable while stalled, may insert bubbles, and must not wait for ready before asserting valid. Nonfinal beats have keep=8'hff; final keep is one of 01,03,07,0f,1f,3f,7f,ff. No zero-length beat, empty frames, interleaved frames or sparse keep. Frame begins after reset or previous accepted last. Reset aborts the transaction on both sides: source resumes with a new frame after reset.

MAC-client bytes begin at destination MAC (not preamble/SFD). FCS omitted, padding retained, no interframe gap or physical signaling. Valid frame length is 60..1514 bytes excluding FCS (64..1518 with FCS). The ingress tests must follow this convention; do not silently accept stripped-padding framing. Strict subset expects received bytes to equal max(60,14+IPv4TotalLength); reject excess or missing bytes. Do not interpret padding as IP data or require its contents to be zero for correctness.

mac_rx_tready intentionally models a stallable producer for simulation. Actual AMD PG210 RX lacks ready and can deliver frames during downstream stalls; physical deployment needs FIFO/drop accounting and an explicit policy. A single frame buffer is sufficient for this baseline. No line-rate or lossless wire reception claim.

## 4. Frame format and byte interpretation

All offsets zero-based from first MAC-client byte; network multi-byte fields big-endian.

| Offset | Width bytes | Field |
|---|---:|---|
| 0 | 6 | destination MAC |
| 6 | 6 | source MAC |
| 12 | 2 | EtherType (0x0800) |
| 14 | 1 | IPv4 Version[7:4]=4, IHL[3:0]=5 |
| 15 | 1 | DSCP/ECN (not interpreted) |
| 16 | 2 | IPv4 total length in bytes |
| 18 | 2 | identification |
| 20 | 2 | reserved flag, DF, MF, fragment offset |
| 22 | 1 | TTL |
| 23 | 1 | protocol=17 (UDP) |
| 24 | 2 | IPv4 header checksum |
| 26 | 4 | IPv4 source address |
| 30 | 4 | IPv4 destination address |
| 34 | 2 | UDP source port |
| 36 | 2 | UDP destination port |
| 38 | 2 | UDP length |
| 40 | 2 | UDP checksum |
| 42 | variable | UDP payload |

For ordinary 1500-byte MTU with 20-byte IPv4 and 8-byte UDP headers, maximum UDP payload is 1472 bytes. The existing processing subsystem may impose a stricter limit; discover it and document any admission filtering before metadata is sent.

Example: wire bytes c0 a8 01 02 mean numeric IPv4 32'hc0a80102, not reversed. Payload begins at frame byte 42 (beat 5 lane 2); output byte zero must occupy rx_tdata[7:0].

## 5. Validation: all checks before output commit

Ethernet:
- Reject frame error, invalid keep, runt, oversized/truncated frame, unsupported EtherType. EtherType 0x8100/0x88a8 (VLAN), IPv6, ARP etc. unsupported.
- No MAC address filtering by default; accept supplied destination MAC including multicast. Optional exact filters may be added only if already required by the repository/test contract, with documented disabled/default behavior. Do not hardcode arbitrary MACs or UDP ports.

IPv4:
- Version 4, IHL=5 only; valid IPv4 options are intentionally unsupported.
- Total length >=28 and <=1500 and consistent with actual collected bytes under Section 3.
- Protocol 17; reject MF=1 or nonzero fragment offset; reserved flag must be zero; DF allowed in either state. Reject TTL=0 as local admission policy; do not decrement TTL because we are not forwarding/routing.
- Validate header checksum over the 20-byte header including received checksum. Fold one's-complement carries until 16 bits; valid sum is 0xffff. Compute network-order words.
- Preserve source and destination numeric addresses. No hardcoded unicast-only filtering; multicast CME destinations are legal.

UDP:
- Length >=8, <=IPv4TotalLength-20, and equal to IPv4TotalLength-20 for conventional UDP-only subset. A shorter valid UDP length can represent RFC 9868 options; explicitly reject as unsupported, not universally malformed.
- Source port zero is permitted by RFC 768; do not invent generic port restrictions. No destination port filtering by default.
- UDP length includes 8-byte header; application length = UDP length-8. Legal empty UDP datagrams are not CME requests: drop before any output metadata unless existing processing contract explicitly supports an empty payload transaction (document decision). Do not create a keep=0 output beat.
- If received checksum is zero, accept checksum-disabled IPv4 UDP. Otherwise sum IPv4 source/destination as four network-order 16-bit words, 0x0011, UDP length, and all UDP bytes including the checksum; pad odd final byte on the right with zero only for arithmetic. Fold carry; sum must equal 0xffff.
- Never include Ethernet pad bytes in UDP checksum or output. Never confuse a nonzero invalid checksum with a disabled checksum.

## 6. Output boundary: existing processing subsystem

Verify against actual smartnic_processing_top and docs/interface_contract.md. Suggested output ports match the handoff's known external interface exactly.

| Signal | Direction at RX top | Width |
|---|---|---:|
| rx_tdata | out | 64 |
| rx_tvalid | out | 1 |
| rx_tready | in | 1 |
| rx_tlast | out | 1 |
| rx_tkeep | out | 8 |
| rx_meta_valid | out | 1 |
| rx_meta_ready | in | 1 |
| rx_src_ip | out | 32 |
| rx_dst_ip | out | 32 |
| rx_src_port | out | 16 |
| rx_dst_port | out | 16 |
| rx_payload_len | out | 16 |

Metadata represents original incoming IPs and UDP ports, not swapped reply addresses. Payload length is application bytes excluding all headers and padding. Metadata handshakes exactly once and before the first payload transfer; prefer a separate cycle. Metadata and valid stable during metadata stall; payload and sidebands stable during data stall. Output beats full except final contiguous low lanes. Last asserted exactly on final meaningful beat. No interleaving. No metadata or data transfer for dropped frames.

If actual interface differs, adapt RX/wrapper and document the precise difference. Do not change the established processing interface without a verified blocker. Do not duplicate a UDP header on the downstream interface.

## 7. Implementation architecture and ownership

Preferred modules (names may be adapted to avoid existing conflicts):
- rx_frame_buffer.sv: bounded shared storage, frame byte count, header access, bad-frame status, receive/drain state.
- ethernet_parser.sv: Ethernet header validation and IP start location.
- ipv4_parser.sv: header parsing/checks, numeric addresses and IP length.
- udp_parser.sv: UDP header validation, checksum, port/length metadata, payload location.
- smartnic_rx_top.sv: orchestration, composition, commit gating, output packing/handshakes.
- Optional small checksum/repacking or integration helper when justified.

One admissible implementation is a controller with CAPTURE, VALIDATE_ETH, VALIDATE_IP, VALIDATE_UDP, EMIT_META, EMIT_PAYLOAD and DROP/DRAIN states. Stage boundaries can be typed field/offset descriptors or simple valid/result handshakes rather than forwarding/copying an entire frame for every stage. Each parser should have independently testable logic. Use existing package/style conventions. A single buffer is owned by one packet until validated and emitted or rejected. A header snapshot from the first 42 bytes can simplify fixed-offset header access; avoid accidental read-before-write on final capture.

Prefer bounded 64-bit-word storage (ceil(1514/8)=190 words) with synthesis-friendly read latency, counters, byte enables, and a small staging/repacking datapath. A one-word-per-cycle folded checksum scan is reasonable; do not unroll an entire MTU into combinational logic. Buffer sizing and exact checksum datapath are engineering choices, not fixed resource/Fmax claims. A small separate header snapshot is fine; avoid redundant full-packet copies. Use explicit bounds checks before indexing, sufficient accumulator/counter widths and no arithmetic underflow. Oversized/malformed input: stop writing beyond capacity but keep accepting/discarding through last; next frame must recover without reset. Packet truncated with last can be rejected; an endless source with no last cannot be safely resynchronized by guessing a boundary (document/reset behavior). Clear ownership/status/valid on reset, not necessarily the entire packet memory.

No output before all validation including captured last/error. Retain frame until last payload handshake. Apply upstream backpressure when storage unavailable; never silently overwrite a held frame. Measure latency for the chosen architecture and document acceptance rate limitations. Optional drop cause/status counters only if cheap and consistent with project style; malformed behavior must be observable in tests even without production counters.

## 8. Performance reporting

The implementation uses a single frame store with eight byte-wide banks and a 42-byte header snapshot. An unaligned read selects a word in each bank and rotates the bytes into wire order. The UDP checksum scan consumes one byte per cycle. The output packs eight bytes per beat, zeroes unqualified lanes, and holds ownership until the final payload handshake. After a framing fault, the capture logic stops writing and waits for the next accepted `last`. See [verification evidence](verification.md) for cycle measurements.

At the handoff's assumed 100 MHz, cycle count N projects to 10*N ns. This is an assumption, not achieved Fmax. At most 190 ingress beats are needed for a full supported frame with no stalls; actual parser latency includes capture, checksum, metadata and output. Report first ingress handshake to metadata handshake, first ingress to last payload handshake, and last ingress to first output separately. Report no-stall figures and stall conditions, plus acceptance interval for successive packets. Do not treat mock inference tests as real throughput or latency. Physical link speed and board timing are not established by the simulated bus.
