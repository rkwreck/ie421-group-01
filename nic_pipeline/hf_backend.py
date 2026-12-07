"""CPU reference adapter for the pinned Qwen baseline; no TPU claim."""
from hashlib import sha256
import json
import platform
from time import perf_counter_ns
from .core import Generation, ms


class FirstTokenTimer:
    def __init__(self):
        self.started = perf_counter_ns()
        self.first_ms = None
        self.seen_prompt = False

    def put(self, value):
        if not self.seen_prompt:
            self.seen_prompt = True
        elif self.first_ms is None:
            value.cpu().tolist()
            self.first_ms = ms(self.started, perf_counter_ns())

    def end(self):
        pass


class HFCPUBackend:
    def __init__(self, model, revision, max_new_tokens=4, model_path=None, threads=4):
        import torch
        import transformers
        from transformers import AutoTokenizer, AutoModelForCausalLM, GenerationConfig
        if max_new_tokens < 1 or threads < 1:
            raise ValueError('max_new_tokens and threads must be positive')
        torch.set_num_threads(threads)
        self.torch = torch
        source = model_path or model
        options = {'local_files_only': True} if model_path else {'revision': revision}
        self.tokenizer = AutoTokenizer.from_pretrained(source, trust_remote_code=False, **options)
        self.model = AutoModelForCausalLM.from_pretrained(
            source, trust_remote_code=False, dtype=torch.float32,
            attn_implementation='eager', **options).to('cpu').eval()
        self.limit = max_new_tokens
        self.generation_config = GenerationConfig(
            max_new_tokens=max_new_tokens, do_sample=False, num_beams=1, use_cache=True,
            bos_token_id=self.model.generation_config.bos_token_id,
            eos_token_id=self.model.generation_config.eos_token_id,
            pad_token_id=self.tokenizer.eos_token_id)
        self.metadata = {
            'backend': 'huggingface-cpu', 'device': 'cpu', 'model': model,
            'revision': revision, 'precision': 'float32', 'max_new_tokens': max_new_tokens,
            'is_mock': False, 'torch_version': torch.__version__,
            'transformers_version': transformers.__version__, 'do_sample': False,
            'prompt_format': 'qwen-chat-v1', 'quantization': None, 'num_beams': 1,
            'torch_threads': threads, 'attention': 'eager',
            'eos_token_id': self.generation_config.eos_token_id,
            'bos_token_id': self.generation_config.bos_token_id,
            'pad_token_id': self.generation_config.pad_token_id, 'use_cache': True,
            'server_platform': {'system': platform.system(), 'release': platform.release(), 'machine': platform.machine()},
            'chat_template_sha256': sha256(self.tokenizer.chat_template.encode()).hexdigest(),
            'snapshot_source': 'local-unverified' if model_path else 'huggingface-pinned',
        }

    def render_prompt(self, prompt):
        return self.tokenizer.apply_chat_template(
            [{'role': 'user', 'content': prompt}], tokenize=False,
            add_generation_prompt=True)

    def tokenize(self, prompt):
        # The chat template already includes special tokens.
        return self.tokenizer(self.render_prompt(prompt), return_tensors='pt', add_special_tokens=False)

    def input_tokens(self, inputs):
        return inputs['input_ids'].shape[-1]

    def generate(self, inputs):
        timer = FirstTokenTimer()
        with self.torch.inference_mode():
            output = self.model.generate(
                **inputs, generation_config=self.generation_config, streamer=timer)
        generated = output[0, self.input_tokens(inputs):].cpu()
        return Generation(generated, int(generated.numel()), timer.first_ms)

    def detokenize(self, output):
        return self.tokenizer.decode(output.text, skip_special_tokens=True)

    def export_contract(self, prompt):
        inputs = self.tokenize(prompt)
        ids = inputs['input_ids'][0].tolist()
        encoded = json.dumps(ids, separators=(',', ':')).encode()
        return {
            'run': self.metadata, 'canonical_prompt': prompt,
            'rendered_prompt': self.render_prompt(prompt), 'input_token_ids': ids,
            'input_token_ids_sha256': sha256(encoded).hexdigest(),
            'label_token_ids_without_special_tokens': {
                word: self.tokenizer.encode(word, add_special_tokens=False)
                for word in ('BUY', 'SELL', 'HOLD')},
            'eos_token_id': self.tokenizer.eos_token_id,
            'note': 'Label IDs are reference encodings, not constraints on generation.',
        }
