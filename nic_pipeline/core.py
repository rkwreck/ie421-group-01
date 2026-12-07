"""Canonical simulated-data pipeline. No CME SBE decoding is implied."""
from dataclasses import dataclass
from decimal import Decimal, InvalidOperation
from hashlib import sha256
from time import perf_counter_ns

PROMPT = 'Classify the market pressure as BUY, SELL, or HOLD. Respond with only one word.'
FIELDS = {'sequence', 'symbol', 'bid', 'ask', 'bid_size', 'ask_size', 'last', 'volume'}


def ms(start, end):
    return (end - start) / 1_000_000


def decode_simulated(payload):
    if not isinstance(payload, dict) or set(payload) != {'format', 'event'}:
        raise ValueError('Expected exactly format and event')
    if payload['format'] != 'simulated-json-v1':
        raise ValueError('Only simulated-json-v1 is implemented; raw CME SBE needs an agreed schema')
    event = payload['event']
    if not isinstance(event, dict) or set(event) != FIELDS:
        raise ValueError('event fields must be: ' + ', '.join(sorted(FIELDS)))
    event = event.copy()
    if not isinstance(event['symbol'], str) or not event['symbol'].isascii() or not event['symbol'].isalnum() or len(event['symbol']) > 16:
        raise ValueError('symbol must be 1-16 ASCII letters/digits')
    for field in ('sequence', 'bid_size', 'ask_size', 'volume'):
        if type(event[field]) is not int or not 0 <= event[field] <= 2**63 - 1:
            raise ValueError(field + ' must be a nonnegative 63-bit integer')
    for field in ('bid', 'ask', 'last'):
        # Strings preserve exact decimal prices across Python/RTL fixture generators.
        value = event[field]
        if not isinstance(value, str) or len(value) > 32:
            raise ValueError(field + ' must be a decimal string of at most 32 characters')
        try:
            number = Decimal(value)
        except InvalidOperation as exc:
            raise ValueError('Invalid price') from exc
        if not number.is_finite() or not 0 < number < Decimal('1e12') or number.as_tuple().exponent < -9:
            raise ValueError('Price must be positive, finite, below 1e12, and have at most 9 decimals')
        event[field] = format(number, 'f')
    if Decimal(event['bid']) > Decimal(event['ask']):
        raise ValueError('bid must not exceed ask')
    return event


def assemble_prompt(event):
    # Fixed order and separators: teammates must use these exact UTF-8 bytes.
    order = ('sequence', 'symbol', 'bid', 'ask', 'bid_size', 'ask_size', 'last', 'volume')
    return PROMPT + '\n' + ' '.join(f'{key}={event[key]}' for key in order) + '\nAnswer:'


@dataclass
class Generation:
    text: object
    output_tokens: int | None
    ttft_ms: float | None


class MockBackend:
    """Transport/test fixture, NOT an LLM or a financial decision rule."""
    metadata = {'backend': 'mock', 'device': 'cpu', 'model': None, 'revision': None,
                'precision': None, 'max_new_tokens': None, 'is_mock': True}

    def tokenize(self, prompt):
        return prompt.encode('utf-8')

    def generate(self, inputs):
        return Generation('HOLD', None, None)

    def detokenize(self, output):
        return output.text

    def input_tokens(self, inputs):
        return None


class Pipeline:
    def __init__(self, backend):
        self.backend = backend

    def run(self, payload):
        start = perf_counter_ns()
        event = decode_simulated(payload)
        decoded = perf_counter_ns()
        prompt = assemble_prompt(event)
        assembled = perf_counter_ns()
        inputs = self.backend.tokenize(prompt)
        tokenized = perf_counter_ns()
        output = self.backend.generate(inputs)
        generated = perf_counter_ns()
        text = self.backend.detokenize(output).strip()
        finished = perf_counter_ns()
        label = text if text in {'BUY', 'SELL', 'HOLD'} else None
        return {
            'sequence': event['sequence'], 'response': text, 'label': label,
            'valid_label': label is not None,
            'input_format': payload['format'], 'prompt_sha256': sha256(prompt.encode()).hexdigest(),
            'prompt_template_sha256': sha256(PROMPT.encode()).hexdigest(),
            'run': dict(self.backend.metadata),
            'metrics': {
                'decode_ms': ms(start, decoded), 'prompt_ms': ms(decoded, assembled),
                'tokenize_ms': ms(assembled, tokenized),
                'preprocessing_ms': ms(start, tokenized),
                'inference_ms': ms(tokenized, generated),
                'detokenize_ms': ms(generated, finished),
                'pipeline_ms': ms(start, finished),
                'inference_ttft_ms': output.ttft_ms,
                'input_tokens': self.backend.input_tokens(inputs),
                'output_tokens': output.output_tokens,
            },
        }
