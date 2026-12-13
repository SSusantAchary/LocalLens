#!/usr/bin/env python3
"""Evaluate the small, redistributable LocalLens sample corpus."""
import argparse
import json
import os
from pathlib import Path
import shutil
import statistics
import subprocess
import tempfile
import time


def run(cli, arguments, env):
    completed = subprocess.run(
        [str(cli), *arguments], env=env, text=True, check=True, capture_output=True,
    )
    if completed.stderr:
        raise RuntimeError(completed.stderr.strip())
    return json.loads(completed.stdout)


def main():
    project = Path(__file__).resolve().parent.parent
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    parser.add_argument("runtime", type=Path)
    parser.add_argument("checkpoint", type=Path)
    args = parser.parse_args()
    queries = json.loads((project / "evals/sample-queries.json").read_text(encoding="utf-8"))
    with tempfile.TemporaryDirectory(prefix="locallens-eval-") as directory:
        root = Path(directory)
        corpus = root / "Sample Files"
        shutil.copytree(project / "Resources/Demo", corpus)
        env = os.environ | {
            "LOCALLENS_DATA": str(root / "Data"),
            "LOCALLENS_WORKER": str(project / "Worker"),
            "LOCALLENS_RUNTIME": str(args.runtime.resolve()),
            "LOCALLENS_MODEL": str(args.checkpoint.resolve()),
        }
        index = run(args.cli.resolve(), ["index", str(corpus)], env)
        if index["unavailable"] or index.get("semanticIssue"):
            raise RuntimeError(f"Sample corpus failed to index: {index}")
        results = []
        for entry in queries:
            started = time.perf_counter()
            hits = run(args.cli.resolve(), ["search", entry["query"], "--" + entry["mode"]], env)
            elapsed = (time.perf_counter() - started) * 1000
            rank = next((
                i for i, hit in enumerate(hits, 1)
                if Path(hit["path"]).name in entry["relevant"]
                and ("page" not in entry or entry["page"] == hit.get("page"))
            ), None)
            results.append(entry | {"rank": rank, "cold_process_ms": round(elapsed, 1)})
    print(json.dumps({
        "files": index["files"],
        "queries": len(results),
        "success_at_1": sum(entry["rank"] == 1 for entry in results) / len(results),
        "success_at_5": sum(entry["rank"] is not None and entry["rank"] <= 5 for entry in results) / len(results),
        "mrr": sum(1 / entry["rank"] for entry in results if entry["rank"]) / len(results),
        "median_cold_process_ms": statistics.median(entry["cold_process_ms"] for entry in results),
        "results": results,
    }, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
