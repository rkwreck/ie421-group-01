<!-- RX_NETWORKING_RULES_BEGIN -->
## RX networking extension

- Before working on the Ethernet-to-UDP-payload RX path, read the project-local smartnic-networking skill, the existing architecture and verification skills, and docs/RX_PROTOCOL_CONTRACT.md and docs/RX_VERIFICATION_PLAN.md.
- Preserve the validated CME-to-UDP processing subsystem and its public interface; inspect actual RTL and docs/interface_contract.md before wiring. Do not replace real inference with a mock in the real-inference acceptance test.
- Implement the documented Ethernet II / nonfragmented IPv4 / conventional UDP subset with full validation before committing metadata or payload. Do not invent packet layouts. Keep unsupported features explicit and drain invalid frames without leaking application data.
- The ingress baseline is a simulated, backpressure-capable MAC-client stream, not a physical Ethernet PHY or a claim of wire-rate reception. AMD PG210 RX has no ready signal; a hardware-facing adapter is deferred.
- Reuse XSim, independent Python reference vectors, and existing regression machinery. Use AMD Ross selectively for RTL elaboration/lint/simulation/synthesis issues and precise AMD documentation. Record fresh test evidence, cycle counts, and unresolved limitations. Do not modify unrelated code, install tools unnecessarily, program hardware, commit, or push unless separately requested.
<!-- RX_NETWORKING_RULES_END -->
