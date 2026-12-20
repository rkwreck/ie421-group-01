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

## Integration boundary

The teammate RX block must strip Ethernet/IP/UDP and present only the UDP payload plus metadata. The teammate TX block must accept the emitted UDP datagram plus IP metadata and add lower-layer framing. No clock-domain crossing, MAC, CMAC, packet buffer, PCIe, HBM controller, pin mapping, or board shell is included here.
