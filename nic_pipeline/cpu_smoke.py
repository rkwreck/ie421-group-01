"""Load the pinned model once, export token contract, and benchmark localhost."""
import argparse
import json
from pathlib import Path
import threading
from .benchmark import run
from .core import assemble_prompt, decode_simulated
from .hf_backend import HFCPUBackend
from .server import make_server


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--config', default='config/baseline.json')
    parser.add_argument('--model-path')
    parser.add_argument('--out', default='results/cpu')
    parser.add_argument('--repeats', type=int, default=3)
    args = parser.parse_args()
    config = json.loads(Path(args.config).read_text())
    backend = HFCPUBackend(config['model'], config['revision'], config['max_new_tokens'],
                           args.model_path, config['torch_threads'])
    dataset = Path('data/simulated.jsonl')
    payload = json.loads(dataset.read_text().splitlines()[0])
    contract = backend.export_contract(assemble_prompt(decode_simulated(payload)))
    target = Path('contracts/baseline-tokens.json')
    target.parent.mkdir(exist_ok=True)
    target.write_text(json.dumps(contract, indent=2) + '\n')
    server = make_server('127.0.0.1', 0, backend)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        summary = run(f'http://127.0.0.1:{server.server_port}', dataset, args.out,
                      repeats=args.repeats, warmup=2)
        print(json.dumps({key: summary[key] for key in
            ('measurement_kind', 'requests', 'valid_responses', 'client_rtt_ms')}, indent=2))
    finally:
        server.shutdown()
        server.server_close()
        thread.join()


if __name__ == '__main__':
    main()
