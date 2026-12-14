#!/usr/bin/env python3
"""Lightweight local OpenAI-compatible proxy for CodeMaker gateway.

Strips unsupported request fields (e.g. `response_format`) before forwarding
requests to the upstream OpenAI-compatible gateway, and serves deterministic
local `/v1/embeddings` vectors (`local-ngram-512`) so `skillevaluator` Tier 1
and Tier 2 checks run cleanly without HTTP 422/404 gateway errors.
"""

from __future__ import annotations

import argparse
import hashlib
import http.client
import http.server
import json
import math
import os
import re
import ssl
import sys
from typing import Any
from urllib.parse import urlsplit

DEFAULT_UPSTREAM_BASE = os.environ.get(
    "CODEMAKER_UPSTREAM_BASE",
    "https://api-code-maker.nie.netease.com/openai/v1",
)
DEFAULT_HOST = "127.0.0.1"
DEFAULT_PORT = 8787
STRIP_FIELDS = ("response_format",)
EMBEDDING_DIM = 512
EMBEDDING_MODEL_NAME = "local-ngram-512"
REQUEST_TIMEOUT_SEC = 180
MAX_PORT = 65535
_TOKEN_RE = re.compile(r"[a-zA-Z0-9_]+|[\u4e00-\u9fff]")


def validate_upstream_url(upstream_url: str) -> tuple[str, str, int, str]:
    """Validate and split upstream base URL into (scheme, host, port, base_path)."""
    clean = upstream_url.strip().rstrip("/")
    parsed = urlsplit(clean)
    scheme = parsed.scheme.lower()
    if scheme not in ("http", "https") or not parsed.hostname:
        raise ValueError(f"Invalid upstream URL (expected http/https with host): {upstream_url!r}")
    port = parsed.port or (443 if scheme == "https" else 80)
    return scheme, parsed.hostname, port, parsed.path.rstrip("/")


def _local_embedding(text: str, dim: int = EMBEDDING_DIM) -> list[float]:
    """Compute a deterministic 512-dim word + char 3-gram hashing vector."""
    vec = [0.0] * dim
    norm_text = text.lower().strip()
    tokens = _TOKEN_RE.findall(norm_text)
    features: list[str] = list(tokens)
    for i in range(len(norm_text) - 2):
        features.append(norm_text[i : i + 3])
    if not features:
        features = [norm_text or " "]
    for feat in features:
        digest = hashlib.blake2b(feat.encode("utf-8"), digest_size=8).digest()
        h = int.from_bytes(digest, "little")
        idx = h % dim
        sign = 1.0 if ((h >> 16) & 1) == 0 else -1.0
        vec[idx] += sign
    norm = math.sqrt(sum(v * v for v in vec)) or 1.0
    return [v / norm for v in vec]


def _handle_local_embeddings(raw_body: bytes) -> tuple[int, bytes]:
    payload = json.loads(raw_body.decode("utf-8"))
    if not isinstance(payload, dict):
        raise ValueError("Embeddings request body must be a JSON object.")
    inp = payload.get("input", "")
    texts = [inp] if isinstance(inp, str) else [str(x) for x in inp]
    model = str(payload.get("model") or EMBEDDING_MODEL_NAME)
    data = [
        {"object": "embedding", "index": idx, "embedding": _local_embedding(text)}
        for idx, text in enumerate(texts)
    ]
    token_est = sum(max(1, len(t) // 4) for t in texts)
    resp = {
        "object": "list",
        "data": data,
        "model": model,
        "usage": {"prompt_tokens": token_est, "total_tokens": token_est},
    }
    return 200, json.dumps(resp).encode("utf-8")


def _strip_unsupported_fields(raw_body: bytes, content_type: str) -> bytes:
    if not raw_body or "json" not in content_type.lower():
        return raw_body
    try:
        payload: Any = json.loads(raw_body.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
        sys.stderr.write(f"[codemaker-proxy] Skipping JSON field strip due to decode error: {exc}\n")
        return raw_body
    if not isinstance(payload, dict):
        return raw_body
    for key in STRIP_FIELDS:
        payload.pop(key, None)
    return json.dumps(payload, ensure_ascii=False).encode("utf-8")


class ProxyHandler(http.server.BaseHTTPRequestHandler):
    """HTTP handler for local health, local embeddings, and upstream forwarding."""

    upstream_base: str = DEFAULT_UPSTREAM_BASE

    def _send_json(self, status: int, body: bytes, content_type: str = "application/json") -> None:
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _build_upstream_path(self) -> str:
        _, _, _, base_path = validate_upstream_url(self.upstream_base)
        path = self.path
        if path.startswith("/openai/v1"):
            suffix = path[len("/openai/v1") :]
        elif path.startswith("/v1"):
            suffix = path[len("/v1") :]
        else:
            suffix = path
        return f"{base_path}{suffix}" or "/"

    def _forward_upstream(self, method: str, raw_body: bytes) -> tuple[int, bytes, str]:
        scheme, host, port, _ = validate_upstream_url(self.upstream_base)
        target_path = self._build_upstream_path()
        headers = {"Content-Type": "application/json"}
        auth = self.headers.get("Authorization")
        if auth:
            headers["Authorization"] = auth
        conn: http.client.HTTPConnection
        if scheme == "https":
            conn = http.client.HTTPSConnection(
                host,
                port,
                timeout=REQUEST_TIMEOUT_SEC,
                context=ssl.create_default_context(),
            )
        else:
            conn = http.client.HTTPConnection(host, port, timeout=REQUEST_TIMEOUT_SEC)
        try:
            body_arg = raw_body if method in ("POST", "PUT", "PATCH") else None
            conn.request(method, target_path, body=body_arg, headers=headers)
            resp = conn.getresponse()
            resp_body = resp.read()
            content_type = resp.getheader("Content-Type", "application/json")
            return resp.status, resp_body, content_type
        finally:
            conn.close()

    def _handle_request(self, method: str) -> None:
        route = self.path.split("?", 1)[0].rstrip("/")
        if method == "GET" and route == "/health":
            info = {
                "status": "ok",
                "service": "codemaker-proxy",
                "embedding_model": EMBEDDING_MODEL_NAME,
                "embedding_dim": EMBEDDING_DIM,
                "upstream": self.upstream_base,
            }
            self._send_json(200, json.dumps(info).encode("utf-8"))
            return

        length = int(self.headers.get("Content-Length", "0") or "0")
        raw_body = self.rfile.read(length) if length > 0 else b""

        if method == "POST" and route.endswith("/embeddings"):
            try:
                status, resp_body = _handle_local_embeddings(raw_body)
            except (UnicodeDecodeError, json.JSONDecodeError, ValueError) as exc:
                status = 400
                resp_body = json.dumps({"error": {"message": str(exc)}}).encode("utf-8")
            self._send_json(status, resp_body)
            return

        content_type = self.headers.get("Content-Type") or ""
        cleaned_body = _strip_unsupported_fields(raw_body, content_type)
        try:
            status, resp_body, resp_ct = self._forward_upstream(method, cleaned_body)
            self._send_json(status, resp_body, resp_ct)
        except Exception as exc:
            msg = json.dumps({"error": {"message": str(exc)}}).encode("utf-8")
            self._send_json(502, msg)

    def do_GET(self) -> None:
        self._handle_request("GET")

    def do_POST(self) -> None:
        self._handle_request("POST")

    def log_message(self, format: str, *args: object) -> None:
        sys.stderr.write(f"[codemaker-proxy] {format % args}\n")


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    """Parse and validate CLI arguments."""
    parser = argparse.ArgumentParser(description="Local proxy for CodeMaker OpenAI-compatible API")
    parser.add_argument("--host", default=DEFAULT_HOST)
    parser.add_argument("--port", type=int, default=DEFAULT_PORT)
    parser.add_argument("--upstream", default=DEFAULT_UPSTREAM_BASE)
    args = parser.parse_args(argv)
    if not args.host or not str(args.host).strip():
        raise ValueError("--host must be non-empty")
    if not 1 <= args.port <= MAX_PORT:
        raise ValueError(f"--port must be between 1 and {MAX_PORT}, got {args.port}")
    validate_upstream_url(args.upstream)
    return args


def main() -> None:
    """Start the local proxy HTTP server."""
    args = parse_args()

    class ConfiguredHandler(ProxyHandler):
        upstream_base = args.upstream.rstrip("/")

    server = http.server.ThreadingHTTPServer((args.host, args.port), ConfiguredHandler)
    print(f"Listening on http://{args.host}:{args.port}/v1 -> {ConfiguredHandler.upstream_base}", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
