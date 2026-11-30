"""Minimal demo microservice.

Exposes /healthz and /metrics (Prometheus text format) without third-party
dependencies. When LEAK_BYTES_PER_SEC > 0 the service keeps every allocation
referenced, which simulates a memory leak for the self-healing demo.
"""
import os
import signal
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

NAME = os.environ.get("SERVICE_NAME", "demo")
PORT = int(os.environ.get("PORT", "8080"))
LEAK_BYTES_PER_SEC = int(os.environ.get("LEAK_BYTES_PER_SEC", "0"))
LEAK_MAX_BYTES = int(os.environ.get("LEAK_MAX_BYTES", str(10**12)))

_leaked: list[bytearray] = []
_requests = 0
_lock = threading.Lock()


def _rss_bytes() -> int:
    with open("/proc/self/statm", encoding="ascii") as fh:
        return int(fh.read().split()[1]) * os.sysconf("SC_PAGE_SIZE")


def _leak_loop() -> None:
    leaked = 0
    while LEAK_BYTES_PER_SEC > 0 and leaked < LEAK_MAX_BYTES:
        # bytearray(n) is zero-filled lazily; touch pages to make them resident.
        chunk = bytearray(LEAK_BYTES_PER_SEC)
        for i in range(0, len(chunk), 4096):
            chunk[i] = 1
        _leaked.append(chunk)
        leaked += LEAK_BYTES_PER_SEC
        time.sleep(1)


class Handler(BaseHTTPRequestHandler):
    def _send(self, code: int, body: str, ctype: str = "text/plain") -> None:
        data = body.encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self) -> None:  # noqa: N802
        global _requests
        if self.path == "/healthz":
            self._send(200, "ok\n")
        elif self.path == "/metrics":
            body = (
                "# TYPE demo_http_requests_total counter\n"
                f'demo_http_requests_total{{service="{NAME}"}} {_requests}\n'
                "# TYPE demo_process_resident_memory_bytes gauge\n"
                f'demo_process_resident_memory_bytes{{service="{NAME}"}} {_rss_bytes()}\n'
            )
            self._send(200, body, "text/plain; version=0.0.4")
        else:
            with _lock:
                _requests += 1
            self._send(200, f'{{"service":"{NAME}","status":"ok"}}\n', "application/json")

    def log_message(self, fmt: str, *args: object) -> None:
        print(f"{NAME} " + fmt % args, flush=True)


if __name__ == "__main__":
    # PID 1 ignores SIGTERM unless a handler is set: exit at once on pod deletion.
    signal.signal(signal.SIGTERM, lambda *_: os._exit(0))
    threading.Thread(target=_leak_loop, daemon=True).start()
    ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
