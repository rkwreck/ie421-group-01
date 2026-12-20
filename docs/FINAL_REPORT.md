# FPGA-Based SmartNIC for Low-Latency LLM Inference on Financial Market Data

*RTL design and simulation of an Ethernet-to-Ethernet inference datapath*

**Arnav Chopra | Rini Khandelwal | Thomas Miranda | Dilan Patel**

IE 421 · Fall 2026 · Group 01

## Abstract

We built a prototype that lets a network card analyze market updates with a small language model and send back a BUY, SELL, or HOLD signal. In RTL simulation, the datapath received an Ethernet frame containing synthetic CME market data, decoded two market updates, ran a pretrained integer transformer, and returned two byte-exact Ethernet response frames without CPU intervention in the processing path. The first response completed after 1,068,471 clock cycles, equivalent to 10.685 ms at the simulated 100 MHz clock. The transformer accounted for 1,068,258 of those cycles (99.98%). Both fixture records produced SELL. The experiment establishes functional integration and quantifies the latency cost of inference. Trading accuracy and physical-board performance remain open questions.

## Motivation

Trading firms operate under strict time limits. A fast trading scheme can take the place of deep packet analysis when there is too little time to perform both. We wanted to see whether the two could coexist, so we put a small language model in FPGA hardware to enable analysis directly in the packet-processing path. Model inference adds latency. Deeper analysis could improve decision accuracy with an appropriate model and data, and that possibility motivates evaluating the trade-off. The project also helped us reason about what newer firms are doing today and how emerging AI hardware could fit alongside existing trading schemes.

The original proposal compared on-FPGA inference with a cloud TPU path. The final project focused on the FPGA datapath and measured where it spends time. The earlier CPU/HTTP prototype remains available as a software reference. [Software reference](SOFTWARE_REFERENCE.md)

## Technical Details

### FPGA implementation

**Receive.** The Ethernet receive logic extracts UDP metadata and payload from Ethernet II and IPv4 traffic. The streaming parser exercised in Dilan’s integration checks the IPv4 header checksum and selects the configured UDP destination port. Its payload buffer holds complete packets and metadata until the decoder can accept them, removes Ethernet padding using the UDP length, and discards incomplete packets on overflow. The separately checked-in RX path uses a frame store and validates a nonzero UDP checksum before delivering the payload.

**Decode and queue.** The CME MDP 3.0 Simple Binary Encoding (SBE) decoder handles a supported subset of Template 46. It validates the packet before emitting supported bid and offer records and skips unsupported entries. The record carries price, quantity, side, level, action, order count and identifiers for correlation. A FIFO holds records while a scheduler feeds one request at a time to the model. The 64-bit streams qualify transfers with ready/valid and identify valid bytes on the final beat.

**Tokenize and infer.** The hardware builds a compact text prompt and streams character tokens into the pretrained integer TinyStories 260K transformer. The pinned model has five transformer layers and a 512-token vocabulary. The wrapper resets context between records and selects the highest score among three allowed token IDs (447 for BUY, 445 for SELL, 457 for HOLD). This makes the output deterministic for a given input and implementation. The model was trained on stories, so its scores serve as a test of the inference datapath. [Model provenance](../FPGA/docs/model_provenance.md)

**Respond.** The UDP formatter encodes the record identifiers and ASCII label in a checksummed UDP datagram. The TX framer adds Ethernet II and IPv4 headers, calculates the IPv4 header checksum, and pads short frames to the 60-byte MAC-client minimum. The host-side Python receiver can validate frame and label data during testing. All model decisions and response construction in the RTL test happen before that independent check. [Interface contract](../FPGA/docs/interface_contract.md)

## Architecture Diagrams

### Custom FPGA implementation

```text
Ethernet II input
       |
       v
IPv4/UDP parser -> Payload buffer -> CME SBE decoder -> Market-record FIFO
                                                               |
                                                               v
                                                        Prompt tokenizer
                                                               |
                                                               v
                                                        Integer transformer
                                                               |
                                                               v
Ethernet II output <- IPv4/Ethernet framer <- UDP formatter <- A/B/C label
```

*Figure 1. Simulated MAC-client boundary. The parser and buffer feed the existing CME processing subsystem. The UDP response enters the TX framer. The fixture source and byte scoreboard are outside this hardware path.*

## RTL Simulation and Results

The testbenches used synthetic CME-formatted fixtures and independently generated expected records, token scores and packet bytes. Latency starts at the first accepted input beat and ends at the final accepted beat of the named response. The second response from the same packet includes queueing behind the first. Each time conversion uses the clock configured in the relevant behavioral testbench.

| Test boundary | Result |
| --- | --- |
| Ethernet input → first Ethernet response, real model | 1,068,471 cycles (10.685 ms at 100 MHz) in Dilan’s complete-path run |
| Transformer within that first response | 1,068,258 cycles (10.683 ms), 99.98% of total; 213 cycles (2.13 µs) elsewhere |
| Ethernet input → both Ethernet responses, real model | One 216-byte input frame, two 60-byte SELL frames; all 120 output bytes matched; second response completed at about 21.21 ms |
| Standalone streaming RX parser | 5 accepted and 3 rejected frames; 6 cycles (24 ns at 250 MHz) from first input beat to first payload beat in the illustrated case |
| Upstream model token regression | 64 of 64 tokens matched the integer reference; average 15,455 cycles per token (154.55 µs at 100 MHz) |
| Complete-path stress, mock model | Four consecutive frames, one rejected TCP frame, eight response frames from the other three, zero buffer-full drops |
| Processing-only stress, mock model | One malformed payload suppressed; six exact UDP replies with a one-entry FIFO that was full for 3,456 cycles |

Two replies over the roughly 21.21 ms full-path fixture correspond to about 94 responses per simulated second for that input and stall pattern. This is a single-packet observation. A sustained rate requires a longer real-model workload with controlled bursts, stalls, and drop accounting.

### End-to-end waveform evidence

Dilan Patel captured these traces directly from the Vivado waveform viewer. The yellow cursor identifies the sampled instant represented in the Value column. The appendix retains the other supplied traces.

![One accepted input, two decoded records, two response frames, and token 445](assets/waveforms/wave-028.png)

*Figure 2. Complete Ethernet-to-Ethernet real-model run (Dilan waveform 29). The second decoded record waits in the FIFO during the first inference. The final count is two Ethernet response frames.*

![First Ethernet frame through streaming RX, payload buffer and CME decoder](assets/waveforms/wave-029.png)

*Figure 3. Receive-side detail (waveform 30). The 216-byte input arrives in 27 beats. The parser starts producing data during ingress, the buffer holds the completed payload and metadata for the decoder, and two decoded entries reach the processing path.*

![Model token 445 becomes class 1 and the final 60-byte Ethernet beat transfers](assets/waveforms/wave-030.png)

*Figure 4. Transmit-side detail (waveform 31). Token 445 selects SELL. The final frame beat is accepted 13 cycles after the model result, including two cycles of receiver backpressure. The final byte mask is 0f.*

![Three output label scores, with SELL the highest on the first prompt](assets/waveforms/wave-011.png)

*Figure 5. Restricted label selection (waveform 12). BUY, SELL and HOLD scores are −4421, −3869 and −13532 on the first prompt. All three match the integer reference.*

![Consecutive frame stress test with three packets stored and eight response frames](assets/waveforms/wave-031.png)

*Figure 6. Complete-path burst stress with a mock model (waveform 32). Three valid packets produce eight replies. The rejected TCP frame produces none.*

### Repository evidence and reproduction

The repository baseline at `2164e1c` documents two complementary real-model integration tests. `tb_smartnic_rx_processing_real` starts at Ethernet RX and ends in UDP, with 1,068,674 cycles to the first 24-byte reply. `tb_smartnic_eth_real` starts at the CME UDP payload and ends at Ethernet TX, with 1,068,441 cycles to the first 60-byte frame. The timings use different boundaries and testbench readiness patterns. [Verification evidence](../FPGA/docs/verification.md)

Dilan’s Vivado 2022.2 package reports 30 passing benches: 26 from the repo baseline, one for his streaming RX parser, and three new integration and buffer benches. Its Ethernet-to-Ethernet numbers and Figures 2–4 and 6 come from the separate `smartnic_wire_top` run. The package identifies `dilan/rx-integration` as its code branch. That ref was unavailable on the team remote when this report was prepared, so the included captures are the evidence for that run. Dilan also records that his Vivado 2022.2 build needed `xelab -O0` to avoid an elaboration crash and an integer normalization mismatch.

For the checked-in baseline, follow the model setup in `FPGA/README.md` and run the XSim modes `rx`, `rxmock`, `rxreal`, `mock` and `real` from the FPGA directory. Run `python3 FPGA/scripts/summarize_simulation.py FPGA/results/evidence` from the repo root to summarize the supported timing logs. The current reporter summarizes the processing and transmit-side runs. Read the RX timing results separately in the verification document. [Simulation setup](../FPGA/README.md#reproduce)

## Conclusion and Future Work

The experiment demonstrates that packet parsing, a real pretrained transformer and response framing can operate together at a simulated Ethernet frame boundary. It also measures the cost of putting inference in the critical path. The first decision spent almost all of its 10.685 ms in the model, so model optimization or selective invocation would have more leverage than reducing the framing latency. A fast trading path alongside selective deeper analysis is a follow-up experiment.

A deployment study would connect a physical MAC, implement clock-domain crossing and explicit line-side burst and drop policies, and run full synthesis, place-and-route, and board measurements. The clock rates here are simulation settings. The integrated streaming RX capture does not check the incoming UDP checksum. Model evaluation would need market-specific training and labeled, representative data to measure whether the deeper analysis improves decisions. The two SELL responses establish byte and reference agreement on the fixture.

## Teammate Division

**Dilan**

- Overview. Ethernet/IPv4/UDP receive, full-path integration, and Vivado simulation captures.
- Input. Ethernet frames containing UDP-encapsulated CME market data.
- Output. Buffered payload and metadata for the CME decoder, plus integration evidence.

**Arnav**

- Overview. CME SBE decoding, record FIFO and scheduling, tokenizer, real model integration, and UDP formatting.
- Input. A validated UDP payload and its network metadata.
- Output. A UDP datagram containing the inference label and identifiers.

**Thomas**

- Overview. Ethernet/IPv4 transmit framing and host-side response verification.
- Input. A formatted UDP datagram and addressing configuration.
- Output. A MAC-client Ethernet frame and independent receive-side checks.

**Rini**

- Overview. Software reference prototype and simulation-based performance reporting.
- Input. Reference market fixtures and RTL simulation logs.
- Output. Functional and timing summaries with explicit measurement boundaries.

## Appendix. Vivado Waveform Gallery

The following gallery retains Dilan Patel’s original capture numbering. Waveforms 12 and 29–32 are shown in the main results section above. The remaining traces cover parser behavior, integer-reference agreement, RTL block checks, and integration stress.

### Waveform 1. RX parser: Ethernet frames in, UDP payloads out

![RX parser: Ethernet frames in, UDP payloads out](assets/waveforms/wave-000.png)

### Waveform 2. RX parser: one good packet, beat by beat

![RX parser: one good packet, beat by beat](assets/waveforms/wave-001.png)

### Waveform 3. RX parser: three bad frames dropped

![RX parser: three bad frames dropped](assets/waveforms/wave-002.png)

### Waveform 4. CME decoder: good packet accepted, truncated packet rejected

![CME decoder: good packet accepted, truncated packet rejected](assets/waveforms/wave-003.png)

### Waveform 5. CME decoder: the price, size and side it extracts

![CME decoder: the price, size and side it extracts](assets/waveforms/wave-004.png)

### Waveform 6. Market data FIFO

![Market data FIFO](assets/waveforms/wave-005.png)

### Waveform 7. Restricted tokenizer

![Restricted tokenizer](assets/waveforms/wave-006.png)

### Waveform 8. UDP formatter

![UDP formatter](assets/waveforms/wave-007.png)

### Waveform 9. Six records through a one-deep FIFO

![Six records through a one-deep FIFO](assets/waveforms/wave-008.png)

### Waveform 10. Token to UDP reply, up close

![Token to UDP reply, up close](assets/waveforms/wave-009.png)

### Waveform 11. Three prompts through the real model

![Three prompts through the real model](assets/waveforms/wave-010.png)

### Waveform 13. One CME packet in, two UDP replies out

![One CME packet in, two UDP replies out](assets/waveforms/wave-012.png)

### Waveform 14. The first microsecond: packet to prompt

![The first microsecond: packet to prompt](assets/waveforms/wave-013.png)

### Waveform 15. The last 70 nanoseconds: answer to UDP reply

![The last 70 nanoseconds: answer to UDP reply](assets/waveforms/wave-014.png)

### Waveform 16. The LLM core on its own: 64 tokens

![The LLM core on its own: 64 tokens](assets/waveforms/wave-015.png)

### Waveform 17. Inside one token

![Inside one token](assets/waveforms/wave-016.png)

### Waveform 18. matvec_unit (matrix-vector multiply)

![matvec_unit (matrix-vector multiply)](assets/waveforms/wave-017.png)

### Waveform 19. weight_store (model weights in ROM)

![weight_store (model weights in ROM)](assets/waveforms/wave-018.png)

### Waveform 20. linear_unit (streamed layer)

![linear_unit (streamed layer)](assets/waveforms/wave-019.png)

### Waveform 21. rmsnorm_unit (normalisation)

![rmsnorm_unit (normalisation)](assets/waveforms/wave-020.png)

### Waveform 22. rope_unit (position encoding)

![rope_unit (position encoding)](assets/waveforms/wave-021.png)

### Waveform 23. attn_head (one attention head)

![attn_head (one attention head)](assets/waveforms/wave-022.png)

### Waveform 24. attn_unit (all 8 heads)

![attn_unit (all 8 heads)](assets/waveforms/wave-023.png)

### Waveform 25. ffn_gate (activation function)

![ffn_gate (activation function)](assets/waveforms/wave-024.png)

### Waveform 26. residual_add (skip connection)

![residual_add (skip connection)](assets/waveforms/wave-025.png)

### Waveform 27. attn_half (attention half of a layer)

![attn_half (attention half of a layer)](assets/waveforms/wave-026.png)

### Waveform 28. ffn_half (feed-forward half of a layer)

![ffn_half (feed-forward half of a layer)](assets/waveforms/wave-027.png)

### Waveform 33. Why the buffer is needed: Ethernet padding

![Why the buffer is needed: Ethernet padding](assets/waveforms/wave-032.png)

### Waveform 34. What happens when the buffer fills up

![What happens when the buffer fills up](assets/waveforms/wave-033.png)
