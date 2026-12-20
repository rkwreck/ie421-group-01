# CME MDP 3.0 to TinyStories SmartNIC subsystem

This directory contains Arnav's self-contained RTL subsystem:

`CME UDP payload -> SBE decoder -> record FIFO -> restricted tokenizer -> real TinyStories transformer -> A/B/C detokenizer -> RFC 768 UDP formatter`

The production-facing top is `rtl/smartnic_processing_top.sv`. It accepts and emits 64-bit AXI-stream-style UDP payload beats with separate IP/UDP metadata. The transformer uses the pinned `tiny-llm-fpga` integer RTL and real exported ROMs; mock inference is parameterized and used only by the stress test.

## Reproduce

Requirements are PowerShell, Vivado/XSim 2025.2.1, the U55C device files, Git, and the bundled AMD Python/NumPy environment.

```powershell
./scripts/fetch_upstream.ps1
./scripts/fetch_model.ps1
./scripts/run_tests.ps1 -Mode unit
./scripts/run_tests.ps1 -Mode mock
./scripts/run_tests.ps1 -Mode real
./scripts/run_tests.ps1 -Mode upstream
./scripts/run_tests.ps1 -Mode lint
```

`-Mode all` runs the same sequence. Every XSim test is self-checking, must exit successfully, and must print `TEST_PASS`; the runner rejects a clean exit without that marker. Sources are enumerated explicitly. Logs are written under `results/evidence/` and Vivado lint output under `vivado_agentic_ai_reports/rtl-lint/`.

Downloaded checkpoints, tokenizer binaries, upstream working trees, and generated simulator state are intentionally ignored. Pins, hashes, licenses, generated fixtures, and the upstream patch are source-controlled instead.

See [interface contract](docs/interface_contract.md), [schema notes](docs/cme_schema.md), [model provenance](docs/model_provenance.md), and [verification evidence](docs/verification.md).
