"""Summarize completed SmartNIC XSim runs as JSON."""

import argparse
import json
import re
from pathlib import Path


def read_passed_log(directory, bench):
    path = directory / f"{bench}.log"
    log = path.read_text(encoding="utf-8", errors="replace")
    if not re.search(rf"^TEST_PASS {re.escape(bench)}(?:\s|$)", log, re.MULTILINE):
        raise ValueError(f"{path} has no passing test marker")
    return log


def summarize(directory):
    clock_hz = 100_000_000  # 10 ns period in the checked-in benches
    core_log = read_passed_log(directory, "tb_llm_stream_wrapper_real")
    real_log = read_passed_log(directory, "tb_smartnic_processing_real")
    mock_log = read_passed_log(directory, "tb_smartnic_processing_mock")

    core = [
        {"request": int(request), "vector": int(vector), "token": int(token),
         "cycles": int(cycles), "simulated_ms": int(cycles) * 1000 / clock_hz}
        for request, vector, token, cycles in re.findall(
            r"^REAL_RESULT request=(\d+) vector=(\d+) token=(\d+) core_cycles=(\d+)$",
            core_log, re.MULTILINE
        )
    ]
    completions = [
        (int(datagram), int(cycle))
        for datagram, cycle in re.findall(
            r"^REAL_PACKET datagram=(\d+) cycles=(\d+)$", real_log, re.MULTILINE
        )
    ]
    ingress = re.findall(r"^REAL_INGRESS cycle=(\d+)$", real_log, re.MULTILINE)
    mock = re.findall(
        r"^TEST_PASS tb_smartnic_processing_mock datagrams=(\d+) full_cycles=(\d+)$",
        mock_log, re.MULTILINE
    )
    if ([row["request"] for row in core] != [0, 1, 2]
            or any(row["cycles"] <= 0 for row in core)
            or [index for index, _ in completions] != [0, 1]
            or completions[0][1] >= completions[1][1]
            or len(ingress) > 1
            or len(mock) != 1):
        raise ValueError("Expected one complete set of core, real packet, and mock stress results")

    start = int(ingress[0]) if ingress else None
    if start is not None and start >= completions[0][1]:
        raise ValueError("Packet ingress must precede the response completions")
    window_cycles = completions[-1][1] - start if start is not None else None
    report = {
        "measurement_kind": "rtl_behavioral_simulation",
        "nominal_clock_hz": clock_hz,
        "isolated_real_core": core,
        "real_udp_subsystem": {
            "input_packets": 1,
            "first_accepted_rx_payload_cycle": start,
            "responses": [
                {"datagram": index, "completion_cycle": cycle,
                 "latency_cycles": cycle - start if start is not None else None,
                 "simulated_latency_ms": (cycle - start) * 1000 / clock_hz
                 if start is not None else None}
                for index, cycle in completions
            ],
            "completion_gap_cycles": completions[1][1] - completions[0][1],
            "fixture_window_cycles": window_cycles,
            "fixture_responses_per_simulated_second": (
                len(completions) * clock_hz / window_cycles if window_cycles is not None else None
            ),
        },
        "mock_fifo_stress": {"datagrams": int(mock[0][0]), "fifo_full_cycles": int(mock[0][1])},
    }
    if (directory / "tb_smartnic_eth_real.log").exists():
        report["real_ethernet_path"] = summarize_ethernet(directory, completions, clock_hz)
    return report


def summarize_ethernet(directory, udp_completions, clock_hz):
    """Optional: the same fixture through smartnic_eth_top, ending at the Ethernet frame."""
    log = read_passed_log(directory, "tb_smartnic_eth_real")
    frames = [
        (int(frame), int(cycle))
        for frame, cycle in re.findall(r"^ETH_FRAME frame=(\d+) cycles=(\d+)$", log, re.MULTILINE)
    ]
    ingress = re.findall(r"^ETH_INGRESS cycle=(\d+)$", log, re.MULTILINE)
    if ([index for index, _ in frames] != [0, 1] or frames[0][1] >= frames[1][1]
            or len(ingress) != 1 or int(ingress[0]) >= frames[0][1]):
        raise ValueError("Expected one ingress marker and two ordered Ethernet frames")
    start = int(ingress[0])
    window = frames[-1][1] - start
    return {
        "first_accepted_rx_payload_cycle": start,
        "frames": [
            {"frame": index, "frame_bytes": 60, "completion_cycle": cycle,
             "latency_cycles": cycle - start,
             "simulated_latency_ms": (cycle - start) * 1000 / clock_hz,
             # The two benches apply their readiness pattern at different outputs
             # (UDP vs Ethernet), so this difference is framing plus backpressure,
             # not an isolated framer latency.
             "cycles_after_udp_bench_completion": cycle - udp_completions[index][1]}
            for index, cycle in frames
        ],
        "fixture_window_cycles": window,
        "fixture_frames_per_simulated_second": len(frames) * clock_hz / window,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("evidence_directory", type=Path)
    args = parser.parse_args()
    try:
        report = summarize(args.evidence_directory)
    except (OSError, ValueError) as exc:
        parser.error(str(exc))
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
