# SmartNIC handoff contract

## Receive stream

`smartnic_processing_top` consumes 64-bit UDP payload beats on `rx_tdata` when `rx_tvalid && rx_tready`; `rx_tkeep` qualifies bytes and `rx_tlast` marks the final beat. Metadata has its own `rx_meta_valid/rx_meta_ready` handshake. Source/destination IPv4 addresses and UDP ports are sampled with the packet and preserved in the decoded record. The decoder buffers at most 1472 payload bytes by default and deasserts ready while validating/emitting records.

The payload contract is the CME MDP 3.0 binary packet structure described in `cme_schema.md`; it is not an Ethernet/IP/UDP frame. A malformed/truncated packet is discarded atomically and increments `malformed_packets`.

## Internal record and scheduling

`smartnic_pkg::market_record_t` is a 472-bit packed record containing price mantissa, quantity, security ID, sequence fields, entry metadata, packet timestamp, network metadata, and ingress cycle. One Template 46 MD entry produces one record. Records cross a ready/valid FIFO; the inference scheduler processes them serially.

The tokenizer emits BOS followed by the actual tokenizer byte-fallback IDs for:

`Classify A=BUY B=SELL C=HOLD;P=<mantissa>e-9;Q=<qty>;S=B/O;L=<level>;X=N/C/D;O=<orders>;A=`

The real wrapper resets model context for every record, streams all prompt tokens with increasing positions, and asks for one constrained output token. Label IDs are A/BUY=447, B/SELL=445, C/HOLD=457. Selection is the maximum of the three real signed logits, with deterministic A then B then C tie priority. There is no hardcoded market heuristic.

## Transmit stream

The formatter emits an RFC 768 UDP datagram: the 8-byte UDP header, 12 bytes of correlation data (`packet_seq`, `security_id`, `rpt_seq`), and ASCII `BUY`, `SELL`, or `HOLD`. The total is 23 bytes for BUY and 24 for SELL/HOLD. The IP addresses are separate TX metadata; neither an IPv4 nor Ethernet header is emitted. The UDP checksum includes the IPv4 pseudo-header and maps a computed zero checksum to `0xffff`. Reply IP addresses and ports come from the explicit configuration inputs.

`tx_tvalid/tx_tready` is a standard 64-bit beat handshake; `tx_tkeep` qualifies bytes and `tx_tlast` marks the datagram's final beat. TX metadata has its own handshake. Exact 23/24-byte datagrams are exported in `fixtures/generated/udp_*.mem` and `udp_expected.json`.

## Ethernet/IPv4 framing (`eth_ipv4_tx_framer`)

`rtl/eth_ipv4_tx_framer.sv` (Thomas) consumes the formatter's datagram stream and TX metadata unchanged and emits a complete Ethernet II frame, excluding preamble/SFD and FCS, which the MAC adds. `rtl/smartnic_eth_top.sv` is `smartnic_processing_top` with the framer attached; its `eth_*` stream is the subsystem's output.

| Bytes | Field | Value |
|---|---|---|
| 0-5 / 6-11 | Destination / source MAC | `cfg_dst_mac` / `cfg_src_mac`, sampled per frame |
| 12-13 | EtherType | `0x0800` |
| 14-33 | IPv4 header | version 4, IHL 5, DSCP/ECN 0, total length = 20 + UDP length, identification counts from 0 after reset, DF set, TTL `IP_TTL` (default 64), protocol 17, header checksum, addresses from TX metadata |
| 34- | UDP datagram | formatter output, unmodified |
| to 59 | Padding | zeros up to the 60-byte Ethernet minimum |

Both responses are 24-byte or smaller datagrams, so every response frame is 60 bytes: 8 beats, final `tkeep = 0x0f`. The output is a packed 64-bit stream (first byte in lane 0, full beats except the last, contiguous `tkeep`). The 34-byte header shifts payload by two lanes: output beat `k >= 4` carries input beat `k-4` in lanes 2-7; lanes 0-1 hold header bytes 32-33 on beat 4 and the previous input beat's lanes 6-7 on later beats.

Metadata is accepted only while idle, then the four header beats are sent without waiting for payload. Payload is forwarded combinationally (`s_tready` depends on `m_tready`) with no extra cycle; a downstream AXI-stream register slice can be added for timing. The IPv4 length is committed from `s_udp_len`, which is therefore authoritative: short input is zero-filled, long input is drained, and a final-beat `tkeep` mismatch follows `s_udp_len`; each such frame increments `length_error_count` once. Metadata with a UDP length outside 8-1480 (1500-byte MTU) is dropped together with its payload and counted in `dropped_frames`. Every metadata beat, dropped or not, must be followed by exactly one payload packet; `udp_formatter` guarantees this. `frames_sent` counts emitted frames; `busy` (`eth_framer_busy` on the top) is high from metadata acceptance to the end of the frame or drain.

Golden frames come from `scripts/generate_assets.py` (`--eth-only` regenerates them without the tokenizer): `eth_in.mem`/`eth_out.mem` with per-case lengths, `eth_expected.json`, and `eth_system_expected.mem` for the end-to-end test. The goldens were cross-checked with scapy.

## Host receiver

`nic_pipeline/tx_receiver.py` validates frames offline (`python -m nic_pipeline.tx_receiver decode <file.mem>`, checking every length, padding, and checksum) and receives responses on a UDP socket (`listen`). `ResponseTracker` matches responses to requests by (`packet_seq`, `security_id`, `rpt_seq`) and reports latency from local monotonic timestamps plus label agreement with a reference.

## Integration boundary

`smartnic_rx_top` accepts a simulated 64-bit MAC-client stream on `mac_rx_tdata`, `mac_rx_tvalid`, `mac_rx_tready`, `mac_rx_tkeep`, `mac_rx_tlast` and single-bit frame error `mac_rx_tuser`. It strips Ethernet II, IPv4, UDP and any Ethernet padding. Its UDP payload and metadata outputs connect directly to `smartnic_processing_top`. See [RX protocol contract](RX_PROTOCOL_CONTRACT.md) for accepted framing and rejection rules.

`smartnic_rx_processing_top` exposes the MAC-client input and forwards the processing subsystem's reply configuration and UDP output ports. Both stages share `clk` and a synchronous active-low `rst_n`. On the transmit side, `eth_ipv4_tx_framer` accepts the emitted UDP datagram and adds Ethernet II and IPv4 framing (see above); `smartnic_eth_top` is processing plus TX. A single top that chains RX, processing, and TX is the next integration step.

The 64-bit RX and TX streams must still be adapted to the MAC: the U55C CMAC uses a 512-bit segmented interface at 322 MHz, so width converters and clock-domain crossings are still required. No clock-domain crossing, MAC, CMAC, PCIe, HBM controller, pin mapping, or board shell is included here.
