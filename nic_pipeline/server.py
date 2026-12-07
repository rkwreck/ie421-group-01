"""Single-worker HTTP prototype. Bind to localhost and use an SSH tunnel remotely."""
import argparse
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
from time import perf_counter_ns
from .core import MockBackend, Pipeline, ms

MAX_BODY = 65536


def make_server(host, port, backend):
    pipeline = Pipeline(backend)

    class Handler(BaseHTTPRequestHandler):
        def setup(self):
            super().setup()
            self.connection.settimeout(30)

        def log_message(self, *args):
            pass

        def reply(self, status, data):
            body = json.dumps(data, allow_nan=False).encode()
            self.send_response(status)
            self.send_header('Content-Type', 'application/json')
            self.send_header('Content-Length', str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def do_POST(self):
            start = perf_counter_ns()
            if self.path not in {'/infer', '/echo'}:
                return self.reply(404, {'error': 'Unknown route'})
            try:
                length = int(self.headers.get('Content-Length', '0'))
                if not 0 < length <= MAX_BODY or self.headers.get('Transfer-Encoding'):
                    return self.reply(413, {'error': 'Body must be 1-65536 bytes; chunking unsupported'})
                raw = self.rfile.read(length)
                if len(raw) != length:
                    raise ValueError('Incomplete body')
                payload = json.loads(raw)
                if self.path == '/echo':
                    result = {'echo': payload}
                else:
                    result = pipeline.run(payload)
                # Excludes response serialization/send and OS accept queue time.
                result['server_handler_ms'] = ms(start, perf_counter_ns())
                self.reply(200, result)
            except (ValueError, UnicodeError) as exc:
                self.reply(400, {'error': str(exc)})
            except Exception:
                self.reply(500, {'error': 'Backend failed; check the server console'})
                import traceback
                traceback.print_exc()

    return HTTPServer((host, port), Handler)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--host', default='127.0.0.1')
    parser.add_argument('--port', type=int, default=8000)
    parser.add_argument('--backend', choices=['mock', 'hf-cpu'], default='mock')
    parser.add_argument('--config', help='JSON baseline configuration')
    parser.add_argument('--model')
    parser.add_argument('--model-path', help='Optional local snapshot; provenance is unverified')
    parser.add_argument('--threads', type=int, default=None)
    parser.add_argument('--revision', help='Use a model commit SHA for reproducibility')
    parser.add_argument('--max-new-tokens', type=int, default=None)
    args = parser.parse_args()
    config = {}
    if args.config:
        with open(args.config) as stream:
            config = json.load(stream)
    args.model = args.model or config.get('model')
    args.revision = args.revision or config.get('revision')
    args.max_new_tokens = args.max_new_tokens if args.max_new_tokens is not None else config.get('max_new_tokens', 4)
    args.threads = args.threads if args.threads is not None else config.get('torch_threads', 4)
    if args.backend == 'hf-cpu':
        if not args.model or not args.revision or args.max_new_tokens < 1:
            parser.error('hf-cpu requires --model, --revision and positive --max-new-tokens')
        from .hf_backend import HFCPUBackend
        backend = HFCPUBackend(args.model, args.revision, args.max_new_tokens, args.model_path, args.threads)
    else:
        backend = MockBackend()
    server = make_server(args.host, args.port, backend)
    print(f'Serving {backend.metadata} on http://{args.host}:{server.server_port}', flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == '__main__':
    main()
