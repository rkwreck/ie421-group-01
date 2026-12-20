# RX verification plan

Use native, self-checking SystemVerilog testbenches in Vivado/XSim with independent Python-generated vectors and checks. Reuse the current project's scripts, source manifests, naming and fixture formats whenever practical. No new simulator or pip dependencies are needed; Python struct, ipaddress, pathlib, random and json suffice. Do not claim completion from a waveform inspection alone.

## 1. Reference generation and scoreboarding

- Construct bytes in network order using Python struct or independently implemented byte routines. Generate header and UDP checksums from standard one's-complement arithmetic, with test vectors containing known addresses and port values to catch byte reversal. Include an independently checked known-answer vector (manually calculated or separately implemented checker) so packet construction and expected parsing cannot both share the same bug.
- Generate valid Ethernet II frames with retained minimum padding and no FCS/preamble. Expected metadata and payload bytes come from the original input values, not from the DUT's output or a duplicate of its implementation.
- For each malformed test, start from a valid fixture, apply a controlled mutation, and recompute other checksums/length fields when needed to isolate the targeted error. Ensure incorrect checksum mutations really fail; record why each negative case is rejected.
- Store deterministic vectors in a format compatible with XSim (e.g. hex/mem files plus metadata and expected accept/drop flags). Use seeded pseudorandom tests reproducible from the documented command.
- SV monitor only valid && ready; compare complete output tuples and all payload bytes, keep/last, frame order, metadata-before-payload, one metadata per accepted packet, no extra output from dropped frames. For drops, bound test waiting, drain subsequent accepted frame, and assert no unexpected metadata or payload. Check data and sideband stability across backpressure.
- Fail with nonzero exit or a distinctive fatal marker on timeout, mismatch, protocol violation or leftover expectations. Confirm runner detects failure via existing patterns, not just presence of a PASS string. Preserve old regressions.

## 2. Directed test matrix

Run independently testable Ethernet, IPv4 and UDP stage checks and RX top integration tests. Do not create unnecessarily separate buffers merely for testability.

| Group | Case | Expected |
|---|---|---|
| Ethernet | Correct EtherType and nontrivial MAC bytes | Accept |
| Ethernet | Broadcast/multicast destination | Accept unless existing documented filter explicitly enabled |
| Ethernet | ARP, IPv6, VLAN 0x8100/0x88a8 | Drop |
| Ethernet | Short header/runt; >1514 bytes; excess trailing bytes beyond allowed padding | Drop |
| Ethernet | MAC bad/error sideband on terminal beat and on earlier accepted beat | Drop, no metadata |
| Ethernet | Last with invalid/sparse/zero keep; partial nonfinal keep | Drop and recover |
| IPv4 | Valid IHL 5, DSCP/ECN nonzero, DF clear/set | Accept |
| IPv4 | Wrong version, IHL <5, IHL >5 with valid options | Drop |
| IPv4 | Protocol not 17 | Drop |
| IPv4 | TTL zero; reserved flag one | Drop under project policy |
| IPv4 | MF=1 and/or nonzero fragment offset | Drop; valid DF alone accepted |
| IPv4 | Header checksum corruption | Drop |
| IPv4 | Total length <28, >1500, announced length beyond collected bytes | Drop |
| IPv4 | 20-byte header spans 64-bit boundaries | Correct fields |
| UDP | Valid checksummed datagram with distinct src/dst ports and addresses | Accept |
| UDP | Zero checksum and valid lengths | Accept |
| UDP | Nonzero bad checksum, independently corrupted payload | Drop, including last-byte corruption |
| UDP | Odd-length payload (zero-pad arithmetic only) | Accept |
| UDP | Checksum with repeated end-around carries; valid transmitted 0xffff for computed zero | Accept |
| UDP | UDP length <8, >IP payload, shorter than IP payload with valid IPv4 checksum | Drop, shorter is unsupported UDP options area |
| UDP | Source port 0 with valid checksum and nonempty payload | Accept at network stage unless explicit existing app limit |
| UDP | Legal UDP length 8 (empty payload) | Drop under baseline application admission policy |
| Alignment | Payload sizes 1 through 17 bytes where allowed at RX unit boundary | Every final keep width, lane shift, odd/even checksum, Ethernet padding |
| Alignment | IP length 45,46,47 (UDP payload 17,18,19) | Correct minimum-pad boundary |
| Alignment | MTU-size IPv4 packet (1472-byte application payload) | Accept at RX unit boundary, subject to any documented admission maximum; evidence of clean drop if lower limit configured |
| Alignment | Nonzero padding bytes in otherwise valid short packet | Accept, padding excluded from output/checksum |
| Stream | Continuous valid and always-ready sink | Correct output, measured latency |
| Stream | Gaps in ingress valid, randomized metadata/data ready | Exact data and ordering; stable outputs |
| Stream | Long metadata stall and long payload stall including final beat | Stable hold; correct backpressure |
| Stream | Multiple frames offered back-to-back to ready/valid source | Correct acceptance order; producer respects ready |
| Recovery | Invalid frame followed by valid frame; oversize frame drained then valid | No stale state or payload leakage |
| Reset | Reset in capture, drain, validation, metadata hold, payload hold | Abort, clear outputs, accept fresh frame after reset; test sink/source reset coherently |
| Stress | Diverse mix of valid/invalid, lengths, byte patterns and deterministic random stalls | All expected accepted frames exactly once, no extra data |

If a project-specific maximum or empty policy differs from this table, report the difference and test both normal and out-of-policy cases. Do not force application validation into the network parser. Arbitrary byte sequences can be tested at the UDP payload output even when not CME records.

## 3. Integration

1. RX-only top: run the matrix using a test sink that can verify exact payload/metadata, including arbitrary bytes. Independent Python reference must verify all accepted fixtures.
2. RX + existing processing top with existing mock option, if it already exists: feed real CME fixtures encapsulated in valid Ethernet/IP/UDP, allow randomized gaps/stalls, verify correct mock response, ordering, original processing FIFO behavior. Reuse the validated fixture/expected response from existing tests, not a fabricated market outcome.
3. RX + existing processing top with REAL pretrained weights: wrap existing known-good CME UDP payload(s) in Ethernet and IPv4/UDP headers with matched metadata and correct checksums, use actual core/model. Compare complete output UDP datagram and metadata to the existing fixture/reference, including checksum. Reuse prior tested request sequence when feasible; at minimum one deterministic real request. Verify a malformed frame followed by a valid real request does not trigger extra inference (use observable scheduler/request count or equivalent scoreboard where available).
4. Run the existing processing-subsystem regression unchanged, including actual model tests. Do not change existing fixture expectations to hide regressions. If tests are skipped due to genuine dependency, report NOT RUN and reason; distinguish inherited warnings from new warnings.

The real integration stops at the already implemented UDP formatter. It is Ethernet-to-UDP-datagram, not Ethernet-to-Ethernet. No TX formatter is added here.

## 4. Performance and diagnostics evidence

- Record tool versions and commands, deterministic seeds, simulation run paths and fresh per-test pass/fail/not-run.
- Capture no-stall latency cycles for representative short, normal CME and maximum supported packets. Specify timestamps/handshakes used. Report cycle counts and projected time at assumed 100 MHz. Measure networking-only separately from real end-to-end processing; include backpressure conditions.
- Elaborate RX top and integrated RX/processing wrapper with XSim and run lint with available AMD Ross/Vivado workflow targeting the actual U55C part obtained locally. Document new warnings and fix project-owned critical warnings. Existing upstream model warnings may be listed as inherited only if verified.
- If inexpensive and locally supported, synthesize RX-only design to sanity-check bounded synthesizable RTL, RAM inference and warning status. Do not run lengthy whole-transformer implementation or make synthesis mandatory if tool/time/license availability genuinely blocks it. Record synthesis status, actual part, constraints and evidence; no post-route or achieved Fmax claims.
- Existing processing source change is exceptional: if necessary, document root cause, narrow dirty diff and regression evidence. End with git status/diff check where available; no commits/pushes.

## 5. Acceptance summary format

Report each check separately: Ethernet parser; IPv4 parser; UDP parser; RX top; randomized stress; malformed recovery; reset behavior; mock integration; real integration; original processing regressions; lint/elaboration; optional RX synthesis. Mark PASS/FAIL/NOT RUN, command/run evidence and important counts. List exact new/modified paths, any compatibility deviations, known limitations and shortest reproduction command. Never claim a PASS without fresh evidence.
