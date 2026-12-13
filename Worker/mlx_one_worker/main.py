"""Private LocalLens text retrieval subprocess."""
import argparse
import hashlib
import json
import os
import sys
import time
from contextlib import redirect_stdout
from pathlib import Path

OPERATIONS = (
    "handshake", "capabilities", "health", "load_model", "unload_model",
    "embed_text", "embed_batch", "memory_stats", "shutdown",
)
MAX_LINE = 512 * 1024


class RequestError(Exception):
    def __init__(self, code, message):
        super().__init__(message)
        self.code = code


class Worker:
    def __init__(self, checkpoint, manifest, device):
        self.checkpoint = checkpoint
        self.device = device
        self.manifest = manifest
        self.model = None
        self.mx = None
        self.embed = None

    def load(self):
        if self.model is not None:
            return
        if not self.checkpoint.is_dir():
            raise RequestError("model_missing", "Install the English document model to enable semantic search.")
        required = self.manifest["files"]
        present = {p.relative_to(self.checkpoint).as_posix() for p in self.checkpoint.rglob("*") if p.is_file()}
        if present != set(required):
            raise RequestError("model_integrity", "The checkpoint has missing or unexpected files.")
        for name, expected in required.items():
            with (self.checkpoint / name).open("rb") as file:
                if hashlib.file_digest(file, "sha256").hexdigest() != expected:
                    raise RequestError("model_integrity", "The checkpoint failed checksum verification.")
        import mlx.core as mx
        import mlx_one
        from mlx_one.retrieval import embed, load_retrieval_model

        if mlx_one.__version__ != "0.1.5" or mx.__version__ != "0.32.2":
            raise RequestError("runtime_version", "The embedded inference runtime is incompatible.")
        mx.set_default_device(mx.gpu if self.device == "gpu" else mx.cpu)
        self.mx = mx
        self.embed = embed
        self.model = load_retrieval_model(
            self.checkpoint, task="embedding", revision=self.manifest["revision"], offline=True,
        )

    def run(self, request):
        if request.get("version") != 1:
            raise RequestError("protocol_version", "Unsupported worker protocol version.")
        operation = request.get("operation")
        if operation not in OPERATIONS:
            raise RequestError("unsupported_operation", "This runtime supports text embeddings.")
        if request.get("profile") not in (None, self.manifest["profile"]):
            raise RequestError("unsupported_profile", "This model profile is unavailable.")
        if operation in ("handshake", "capabilities", "health"):
            return {"operations": OPERATIONS, "loaded": self.model is not None}
        if operation == "shutdown":
            return {}
        if operation == "memory_stats":
            return {"peakBytes": self.mx.get_peak_memory() if self.mx is not None else 0}
        if operation == "unload_model":
            self.model = None
            if self.mx is not None:
                self.mx.clear_cache()
            return {}
        if operation == "load_model":
            self.load()
            return {"loaded": True}
        texts = request.get("texts")
        role = request.get("inputType")
        if (
            not isinstance(texts, list) or not 1 <= len(texts) <= 16
            or any(not isinstance(t, str) or not t.strip() or len(t) > 8192 for t in texts)
            or role not in ("query", "document")
        ):
            raise RequestError("invalid_inputs", "Invalid embedding inputs.")
        self.load()
        result = self.embed(self.model, texts, input_type=role, max_length=self.manifest["maxTokens"])
        if result.dimensions != self.manifest["dimensions"]:
            raise RequestError("model_dimensions", "Unexpected vector dimensions.")
        return {
            "vectors": result.embeddings, "dimensions": result.dimensions,
            "model": self.manifest["id"], "revision": result.revision,
            "device": repr(self.mx.default_device()),
        }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--model", type=Path, required=True)
    parser.add_argument("--manifest", type=Path, required=True)
    parser.add_argument("--device", choices=("gpu", "cpu"), default="gpu")
    args = parser.parse_args()
    os.environ["HF_HUB_OFFLINE"] = "1"
    os.environ["HF_HUB_DISABLE_TELEMETRY"] = "1"
    worker = Worker(args.model, json.loads(args.manifest.read_text(encoding="utf-8")), args.device)
    wire = sys.stdout
    while line := sys.stdin.buffer.readline(MAX_LINE + 1):
        if len(line) > MAX_LINE:
            return
        request = {}
        start = time.monotonic()
        try:
            value = json.loads(line)
            if not isinstance(value, dict) or not isinstance(value.get("id"), str):
                raise RequestError("invalid_request", "A request ID is required.")
            request = value
            with redirect_stdout(sys.stderr):
                result = worker.run(request)
            response = {"status": "ok", "result": result}
        except RequestError as exc:
            response = {"status": "error", "error": {"code": exc.code, "message": str(exc)}}
        except (ValueError, TypeError):
            response = {"status": "error", "error": {"code": "invalid_input", "message": "Request could not be processed."}}
        except Exception:
            response = {"status": "error", "error": {"code": "runtime_failure", "message": "Local inference failed."}}
        response.update(version=1, id=request.get("id"), elapsedMs=(time.monotonic() - start) * 1000)
        wire.write(json.dumps(response, allow_nan=False) + "\n")
        wire.flush()
        if request.get("operation") == "shutdown" and response["status"] == "ok":
            return


if __name__ == "__main__":
    main()
