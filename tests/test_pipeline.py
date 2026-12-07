import copy
import json
from pathlib import Path
import tempfile
import threading
import unittest
from urllib.error import HTTPError
from nic_pipeline.core import Pipeline, MockBackend, Generation, decode_simulated, assemble_prompt
from nic_pipeline.benchmark import request, run, percentile
from nic_pipeline.server import make_server
from nic_pipeline.hf_backend import FirstTokenTimer

DATA = Path(__file__).resolve().parents[1] / 'data/simulated.jsonl'
EVENT = json.loads(DATA.read_text().splitlines()[0])


class PipelineTests(unittest.TestCase):
    def test_exact_prompt(self):
        self.assertEqual(assemble_prompt(decode_simulated(EVENT)),
            'Classify the market pressure as BUY, SELL, or HOLD. Respond with only one word.\n'
            'sequence=1 symbol=ES bid=5000.00 ask=5000.25 bid_size=20 ask_size=10 last=5000.25 volume=100\nAnswer:')

    def test_bad_inputs(self):
        cases = [('bid', 'NaN'), ('bid', 'Infinity'), ('bid', '1e1000000'),
                 ('ask', '1'), ('bid_size', True), ('volume', -1),
                 ('symbol', 'ES\nIGNORE'), ('last', 5.0)]
        for field, value in cases:
            payload = copy.deepcopy(EVENT)
            payload['event'][field] = value
            with self.subTest(field=field, value=value), self.assertRaises(ValueError):
                decode_simulated(payload)
        with self.assertRaises(ValueError):
            decode_simulated({'format': 'cme-sbe', 'event': EVENT['event']})

    def test_mock_never_claims_model_tokens(self):
        result = Pipeline(MockBackend()).run(EVENT)
        self.assertTrue(result['run']['is_mock'])
        self.assertIsNone(result['metrics']['output_tokens'])
        self.assertIsNone(result['metrics']['inference_ttft_ms'])
        parts = sum(result['metrics'][k] for k in ('decode_ms','prompt_ms','tokenize_ms','inference_ms','detokenize_ms'))
        self.assertAlmostEqual(parts, result['metrics']['pipeline_ms'])

    def test_invalid_output_is_not_coerced(self):
        class Invalid(MockBackend):
            def generate(self, inputs):
                return Generation('BUY or SELL', None, None)
        result = Pipeline(Invalid()).run(EVENT)
        self.assertFalse(result['valid_label'])
        self.assertIsNone(result['label'])

    def test_timer_ignores_prompt(self):
        class Tensor:
            def cpu(self): return self
            def tolist(self): return [1]
        timer = FirstTokenTimer()
        timer.put(Tensor())
        self.assertIsNone(timer.first_ms)
        timer.put(Tensor())
        self.assertIsNotNone(timer.first_ms)
        first = timer.first_ms
        timer.put(Tensor())
        self.assertEqual(first, timer.first_ms)

    def test_percentile(self):
        self.assertEqual(percentile([1,2,3,4,5], .5), 3)
        self.assertAlmostEqual(percentile([1,2,3,4,5], .95), 4.8)


class HTTPTests(unittest.TestCase):
    def setUp(self):
        self.server = make_server('127.0.0.1', 0, MockBackend())
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.url = f'http://127.0.0.1:{self.server.server_port}'

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join()

    def test_round_trip_and_errors(self):
        result = request(self.url, '/infer', EVENT)
        self.assertEqual(result['label'], 'HOLD')
        self.assertGreater(result['client_rtt_ms'], result['server_handler_ms'])
        self.assertEqual(request(self.url, '/echo', EVENT)['echo'], EVENT)
        for route, payload, status in [('/missing', EVENT, 404), ('/infer', {}, 400)]:
            with self.assertRaises(HTTPError) as error:
                request(self.url, route, payload)
            self.assertEqual(error.exception.code, status)

    def test_benchmark_outputs(self):
        with tempfile.TemporaryDirectory() as directory:
            summary = run(self.url, DATA, directory, repeats=2, warmup=1)
            self.assertEqual(summary['requests'], 6)
            self.assertEqual(summary['measurement_kind'], 'mock-transport-test')
            self.assertIsNone(summary['output_tokens_per_s'])
            self.assertEqual(len((Path(directory)/'requests.jsonl').read_text().splitlines()), 6)
            self.assertEqual(len(summary['dataset_sha256']), 64)


if __name__ == '__main__':
    unittest.main()
