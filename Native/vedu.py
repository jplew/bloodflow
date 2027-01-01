"""Optional local worker. Only protocol messages go to stdout, never a log."""

import json
import os
import re
import sys

os.environ.update(HF_HUB_OFFLINE="1", TRANSFORMERS_OFFLINE="1", HF_HUB_DISABLE_TELEMETRY="1",
                  TOKENIZERS_PARALLELISM="false", HF_HUB_DISABLE_PROGRESS_BARS="1")

NEGATIVE = re.compile(r"\b(?:no|not|never|without)\b|n['’]t\b", re.I)
CORRECTION = re.compile(r"\b(?:sorry|no[ ,]+wait|never mind|i mean|actually|scratch that)\b", re.I)


def acceptable(raw, result):
    if not result or len(result) > len(raw) * 1.5 + 32 or "<|" in result or "\x00" in result:
        return False
    if not CORRECTION.search(raw):
        if bool(NEGATIVE.search(raw)) != bool(NEGATIVE.search(result)):
            return False
        if len(result) < len(raw) * 0.42:
            return False
    # Preserve precise numerical values and identifiers such as file paths.
    protected = re.findall(r"\b\d+\.\d+\b|https?://[^\s]+|[\w.-]+_[\w.-]+", raw)
    return all(item.rstrip(".,") in result for item in protected)


def clean(model, tokenizer, raw):
    from mlx_lm import stream_generate

    if not raw.strip() or len(raw) > 12000 or "<|" in raw:
        return None
    # Stay inside the model's training window. Never return a partial result.
    chunks = [raw]
    if len(tokenizer.encode(raw)) > 390:
        chunks = []
        for sentence in re.split(r"(?<=[.!?])\s+", raw):
            if chunks and len(tokenizer.encode(chunks[-1] + " " + sentence)) <= 390:
                chunks[-1] += " " + sentence
            else:
                chunks.append(sentence)
    output = []
    for text in chunks:
        n = len(tokenizer.encode(text))
        if not 0 < n <= 390:
            return None
        prompt = tokenizer.apply_chat_template(
            [{"role": "system", "content": "Clean up this dictation."},
             {"role": "user", "content": text}],
            tokenize=True, add_generation_prompt=True, enable_thinking=False)
        tokens = getattr(prompt, "input_ids", prompt)
        pieces = []
        for part in stream_generate(model, tokenizer, prompt=tokens, max_tokens=int(n * 1.4) + 48):
            pieces.append(part.text)
        result = "".join(pieces).strip()
        if not pieces or part.finish_reason != "stop" or not acceptable(text, result):
            return None
        output.append(result)
    return " ".join(output)


def main():
    from mlx_lm import load

    model, tokenizer = load(sys.argv[1])
    if not clean(model, tokenizer, "um hello world"):
        return 1
    print('{"ready":true}', flush=True)
    for line in sys.stdin:
        request = json.loads(line)
        try:
            result = clean(model, tokenizer, request["text"])
        except Exception:
            result = None
        print(json.dumps({"id": request["id"], "text": result}), flush=True)


if __name__ == "__main__":
    sys.exit(main())
