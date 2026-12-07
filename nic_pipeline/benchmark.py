"""Sequential closed-loop replay, not an arrival-rate load test."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import platform
from time import perf_counter_ns
from urllib.request import Request, urlopen
from .core import ms


def request(url, route, payload):
    body = json.dumps(payload, separators=(',', ':')).encode()
    start = perf_counter_ns()
    with urlopen(Request(url.rstrip('/') + route, data=body,
                         headers={'Content-Type': 'application/json'}), timeout=120) as response:
        result = json.load(response)
    result['client_rtt_ms'] = ms(start, perf_counter_ns())
    result['outside_handler_ms'] = result['client_rtt_ms'] - result['server_handler_ms']
    return result


def percentile(values, p):
    values = sorted(values)
    position = (len(values) - 1) * p
    lower = int(position)
    upper = min(lower + 1, len(values) - 1)
    return values[lower] + (values[upper] - values[lower]) * (position - lower)


def run(url, dataset, out, repeats=10, warmup=2):
    if repeats < 1 or warmup < 0:
        raise ValueError('repeats must be positive and warmup nonnegative')
    raw = Path(dataset).read_bytes()
    events = [json.loads(line) for line in raw.splitlines() if line.strip()]
    if not events:
        raise ValueError('Dataset is empty')
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    cold = request(url, '/infer', events[0])
    for index in range(warmup):
        request(url, '/infer', events[index % len(events)])
    echoes = [request(url, '/echo', event) for event in events]
    rows = []
    start = perf_counter_ns()
    for _ in range(repeats):
        for event in events:
            rows.append(request(url, '/infer', event))
    elapsed = (perf_counter_ns() - start) / 1e9
    tokens = [r['metrics']['output_tokens'] for r in rows]
    summary = {
        'measurement_kind': 'mock-transport-test' if rows[0]['run']['is_mock'] else 'cpu-reference',
        'load_model': 'sequential-closed-loop; fresh HTTP connection per request',
        'requests': len(rows), 'valid_responses': sum(r['valid_label'] for r in rows),
        'elapsed_s': elapsed, 'requests_per_s': len(rows) / elapsed,
        'output_tokens_per_s': None if any(t is None for t in tokens) else sum(tokens) / elapsed,
        'client_rtt_ms': {f'p{int(p*100)}': percentile([r['client_rtt_ms'] for r in rows], p) for p in (.5, .95, .99)},
        'echo_client_rtt_ms': {f'p{int(p*100)}': percentile([r['client_rtt_ms'] for r in echoes], p) for p in (.5, .95, .99)},
        'run': rows[0]['run'], 'python': platform.python_version(),
        'client_platform': {'system': platform.system(), 'release': platform.release(), 'machine': platform.machine()},
        'dataset_sha256': sha256(raw).hexdigest(), 'warmup_requests': warmup,
        'cold_request': cold, 'dataset_events': len(events),
        'note': 'Echo is a separate no-inference RTT baseline, not pure network latency. No host-clock subtraction.',
    }
    for name, records in [('requests.jsonl', rows), ('echo.jsonl', echoes)]:
        (out / name).write_text(''.join(json.dumps(row) + '\n' for row in records))
    (out / 'summary.json').write_text(json.dumps(summary, indent=2) + '\n')
    return summary


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--url', default='http://127.0.0.1:8000')
    parser.add_argument('--dataset', default='data/simulated.jsonl')
    parser.add_argument('--out', default='results/local')
    parser.add_argument('--repeats', type=int, default=10)
    parser.add_argument('--warmup', type=int, default=2)
    args = parser.parse_args()
    print(json.dumps(run(args.url, args.dataset, args.out, args.repeats, args.warmup), indent=2))


if __name__ == '__main__':
    main()
