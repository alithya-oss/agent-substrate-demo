"""Minimal demo microservice.

Exposes /healthz and /metrics (Prometheus text format) without third-party
dependencies. When LEAK_BYTES_PER_SEC > 0 the service keeps every allocation
referenced, which simulates a memory leak for the self-healing demo.

Other faults, all off by default (see workspaces/services/README.md):
LOAD_MIB_PER_RPS (memory follows traffic), CRASH_AFTER_SECONDS (process exits),
UPSTREAM_URL (answers 502 when the upstream fails), FAULT_ENDPOINT=on (POST /fault
makes the service answer 503 until /fault/clear or a restart).
"""
import os
import signal
import threading
import time
import urllib.request
from collections import deque
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

NAME = os.environ.get("SERVICE_NAME", "demo")
PORT = int(os.environ.get("PORT", "8080"))
LEAK_BYTES_PER_SEC = int(os.environ.get("LEAK_BYTES_PER_SEC", "0"))
LEAK_MAX_BYTES = int(os.environ.get("LEAK_MAX_BYTES", str(10**12)))

LOAD_MIB_PER_RPS = float(os.environ.get("LOAD_MIB_PER_RPS", "0"))
CRASH_AFTER_SECONDS = int(os.environ.get("CRASH_AFTER_SECONDS", "0"))
UPSTREAM_URL = os.environ.get("UPSTREAM_URL", "")
FAULT_ENDPOINT = os.environ.get("FAULT_ENDPOINT", "off") == "on"
RATE_WINDOW_SECONDS = 10
_leaked: list[bytearray] = []
_requests: dict[int, int] = {}
_stamps: deque[float] = deque()
_ballast = bytearray()
_degraded = False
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


def _count(code: int) -> None:
    now = time.monotonic()
    with _lock:
        _requests[code] = _requests.get(code, 0) + 1
        _stamps.append(now)


def _rate(now: float) -> float:
    """Requests per second over the last RATE_WINDOW_SECONDS."""
    with _lock:
        while _stamps and _stamps[0] < now - RATE_WINDOW_SECONDS:
            _stamps.popleft()
        return len(_stamps) / RATE_WINDOW_SECONDS


def _ballast_mib(rate: float, mib_per_rps: float) -> int:
    return int(rate * mib_per_rps)


def _load_loop() -> None:
    """Resize the ballast to follow traffic: memory plateaus, it does not grow with time."""
    global _ballast
    while LOAD_MIB_PER_RPS > 0:
        target = _ballast_mib(_rate(time.monotonic()), LOAD_MIB_PER_RPS)
        if abs(target - len(_ballast) // 2**20) >= 1:
            _ballast = bytearray()  # free the old block first: old + new would exceed the memory limit
            chunk = bytearray(target * 2**20)
            for i in range(0, len(chunk), 4096):
                chunk[i] = 1
            _ballast = chunk
            del chunk  # the local would keep the block alive during the next resize
        time.sleep(1)


def _crash_loop() -> None:
    time.sleep(CRASH_AFTER_SECONDS)
    os._exit(1)


def _metrics() -> str:
    with _lock:
        counts = sorted(_requests.items())
    lines = "".join(
        f'demo_http_requests_total{{service="{NAME}",code="{code}"}} {n}\n' for code, n in counts
    )
    return (
        "# TYPE demo_http_requests_total counter\n"
        + lines
        + "# TYPE demo_process_resident_memory_bytes gauge\n"
        + f'demo_process_resident_memory_bytes{{service="{NAME}"}} {_rss_bytes()}\n'
    )


def _status() -> int:
    """Status code of a non-health request: degraded, upstream failure, or ok."""
    if _degraded:
        return 503
    if UPSTREAM_URL:
        try:
            with urllib.request.urlopen(UPSTREAM_URL, timeout=2) as resp:  # noqa: S310
                if not 200 <= resp.status < 300:
                    return 502
        except Exception:  # noqa: BLE001
            return 502
    return 200


class Handler(BaseHTTPRequestHandler):
    def _send(self, code: int, body: str, ctype: str = "text/plain") -> None:
        data = body.encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self) -> None:  # noqa: N802
        if self.path == "/healthz":
            self._send(200, "ok\n")
        elif self.path == "/metrics":
            self._send(200, _metrics(), "text/plain; version=0.0.4")
        else:
            code = _status()
            _count(code)
            self._send(code, f'{{"service":"{NAME}","status":"{"ok" if code == 200 else "error"}"}}\n', "application/json")

    def do_POST(self) -> None:  # noqa: N802
        global _degraded
        if FAULT_ENDPOINT and self.path in ("/fault", "/fault/clear"):
            _degraded = self.path == "/fault"
            self._send(200, f"degraded={_degraded}\n")
        else:
            self._send(404, "not found\n")

    def log_message(self, fmt: str, *args: object) -> None:
        print(f"{NAME} " + fmt % args, flush=True)


if __name__ == "__main__":
    # PID 1 ignores SIGTERM unless a handler is set: exit at once on pod deletion.
    signal.signal(signal.SIGTERM, lambda *_: os._exit(0))
    threading.Thread(target=_leak_loop, daemon=True).start()
    threading.Thread(target=_load_loop, daemon=True).start()
    if CRASH_AFTER_SECONDS > 0:
        threading.Thread(target=_crash_loop, daemon=True).start()
    ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
