"""One-command local smoke benchmark with a mock backend."""
import json
from pathlib import Path
import threading
from .benchmark import run
from .core import MockBackend
from .server import make_server


def main():
    root = Path(__file__).resolve().parents[1]
    server = make_server('127.0.0.1', 0, MockBackend())
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        summary = run(f'http://127.0.0.1:{server.server_port}',
                      root/'data/simulated.jsonl', root/'results/smoke', repeats=10)
        print(json.dumps({k: summary[k] for k in
                         ('measurement_kind', 'requests', 'valid_responses', 'client_rtt_ms')}, indent=2))
    finally:
        server.shutdown()
        server.server_close()
        thread.join()


if __name__ == '__main__':
    main()
