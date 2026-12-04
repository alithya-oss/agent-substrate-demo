"""Alert relay for the agent actor (actor mode).

Alertmanager cannot present a client certificate or set the ate-target-actor header, so it posts
to this relay. The relay forwards POST /alert to the atenet-router over mTLS (pod identity
certificate) with the target actor taken from its own configuration, never from the caller.
The router wakes the suspended actor and the actor's answer is passed back unchanged, so
Alertmanager retries on 5xx.

After IDLE_SUSPEND_SECONDS without an alert, the relay asks the control plane to suspend the actor
(SuspendActor on api.ate-system.svc, gRPC over mTLS with the same pod certificate). Agent Substrate
v1.0.1 has no idle suspend of its own. The relay holds the role editor on atespace agent-demo,
the smallest role that may suspend; the actor it suspends is fixed by ACTOR_TARGET.
"""
import http.client
import logging
import os
import ssl
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit

log = logging.getLogger("relay")
PORT = int(os.environ.get("PORT", "8080"))
ROUTER_URL = os.environ.get("ROUTER_URL", "https://atenet-router.ate-system.svc:443")
ROUTER_SERVER_NAME = os.environ.get("ROUTER_SERVER_NAME", "atenet-router.ate-system.svc")
ROUTER_CERT = os.environ.get("ROUTER_CERT", "/run/router/credential-bundle.pem")
ROUTER_CA = os.environ.get("ROUTER_CA", "/run/router/router-ca.pem")
ACTOR_TARGET = os.environ.get("ACTOR_TARGET", "agent-demo/alert-receiver")
TIMEOUT = float(os.environ.get("ROUTER_TIMEOUT_SECONDS", "60"))
MAX_BODY = 1_000_000
# 0 disables the idle suspend.
IDLE_SUSPEND_SECONDS = float(os.environ.get("IDLE_SUSPEND_SECONDS", "600"))
IDLE_CHECK_SECONDS = float(os.environ.get("IDLE_CHECK_SECONDS", "15"))
ATE_API_TARGET = os.environ.get("ATE_API_TARGET", "api.ate-system.svc:443")
ATE_API_SERVER_NAME = os.environ.get("ATE_API_SERVER_NAME", "api.ate-system.svc")
SUSPEND_METHOD = "/substrate.ateapi.v1.Control/SuspendActor"


def _field(number: int, value: bytes) -> bytes:
    """One length-delimited protobuf field (wire type 2); lengths here stay under 2^14."""
    length, out = len(value), b""
    while True:
        byte, length = length & 0x7F, length >> 7
        out += bytes([byte | (0x80 if length else 0)])
        if not length:
            break
    return bytes([number << 3 | 2]) + out + value


def suspend_request(target: str) -> bytes:
    """SuspendActorRequest{actor: ObjectRef{atespace, name}}, encoded by hand: no protobuf dependency."""
    atespace, name = target.split("/", 1)
    return _field(1, _field(1, atespace.encode()) + _field(2, name.encode()))


def _split_bundle(pem: bytes) -> tuple[bytes, bytes]:
    """The pod credential bundle holds the private key, then the certificate chain."""
    marker = b"-----END "
    end = pem.index(marker)
    end = pem.index(b"-----", end + len(marker)) + 5
    return pem[:end] + b"\n", pem[end:].lstrip()


def suspend_actor() -> None:
    """Call SuspendActor for ACTOR_TARGET. Suspending a suspended actor is a success."""
    import grpc  # only the relay pod needs it, not the unit tests

    with open(ROUTER_CERT, "rb") as f:  # re-read: the kubelet rotates it
        key, chain = _split_bundle(f.read())
    with open(ROUTER_CA, "rb") as f:  # servicedns trust bundle, it also signs the API certificate
        ca = f.read()
    creds = grpc.ssl_channel_credentials(root_certificates=ca, private_key=key, certificate_chain=chain)
    options = [("grpc.ssl_target_name_override", ATE_API_SERVER_NAME)]
    with grpc.secure_channel(ATE_API_TARGET, creds, options=options) as channel:
        channel.unary_unary(SUSPEND_METHOD)(suspend_request(ACTOR_TARGET), timeout=300)


class IdleSuspender:
    """Suspends the actor once, IDLE_SUSPEND_SECONDS after the last alert."""

    def __init__(self, suspend=suspend_actor, clock=time.monotonic):
        self._suspend, self._clock = suspend, clock
        self._lock = threading.Lock()
        self._last_alert: float | None = None  # None: nothing woke the actor since the last suspend
        self._in_flight = 0

    def alert_started(self) -> None:
        with self._lock:
            self._in_flight += 1
            self._last_alert = self._clock()

    def alert_finished(self) -> None:
        with self._lock:
            self._in_flight -= 1
            self._last_alert = self._clock()

    def tick(self) -> bool:
        """Suspend if idle long enough. Returns True when a suspend was made."""
        with self._lock:
            due = (IDLE_SUSPEND_SECONDS > 0 and self._in_flight == 0 and self._last_alert is not None
                   and self._clock() - self._last_alert >= IDLE_SUSPEND_SECONDS)
            last = self._last_alert
        if not due:
            return False
        try:
            self._suspend()
        except Exception as err:  # noqa: BLE001 -- logged, retried on the next tick
            log.error("suspend of %s failed, will retry: %s", ACTOR_TARGET, err)
            return False
        with self._lock:
            if self._last_alert == last:  # no alert arrived during the suspend
                self._last_alert = None
        log.info("suspended %s after %.0f s without an alert", ACTOR_TARGET, IDLE_SUSPEND_SECONDS)
        return True

    def run(self) -> None:
        while True:
            time.sleep(IDLE_CHECK_SECONDS)
            self.tick()


IDLE = IdleSuspender()


def connect() -> http.client.HTTPConnection:
    url = urlsplit(ROUTER_URL)
    if url.scheme == "http":  # tests only
        return http.client.HTTPConnection(url.hostname, url.port or 80, timeout=TIMEOUT)
    # Certificate and CA are re-read per request: the kubelet rotates them.
    ctx = ssl.create_default_context(cafile=ROUTER_CA)
    ctx.load_cert_chain(ROUTER_CERT)
    return http.client.HTTPSConnection(url.hostname, url.port or 443, context=ctx, timeout=TIMEOUT)


class Handler(BaseHTTPRequestHandler):
    def _reply(self, code: int, body: bytes = b"", ctype: str = "application/json") -> None:
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self) -> None:  # noqa: N802
        if self.path == "/healthz":  # answered locally: must not wake the actor
            return self._reply(200, b"ok", "text/plain")
        self._reply(404, b'{"error":"not found"}')

    def do_POST(self) -> None:  # noqa: N802
        if self.path != "/alert":
            return self._reply(404, b'{"error":"not found"}')
        length = int(self.headers.get("Content-Length") or 0)
        if length > MAX_BODY:
            return self._reply(413, b'{"error":"too large"}')
        data = self.rfile.read(length)
        IDLE.alert_started()
        try:
            conn = connect()
            conn.request("POST", "/alert", body=data, headers={
                "Content-Type": "application/json",
                "ate-target-actor": ACTOR_TARGET,
            })
            resp = conn.getresponse()
            body = resp.read()
            log.info("forwarded alert to %s: %s", ACTOR_TARGET, resp.status)
            self._reply(resp.status, body, resp.getheader("Content-Type") or "application/json")
            conn.close()
        except (OSError, http.client.HTTPException) as err:
            log.error("router error: %s", err)
            self._reply(502, b'{"error":"router unreachable"}')
        finally:
            IDLE.alert_finished()

    def log_message(self, fmt: str, *args) -> None:
        log.debug("%s %s", self.address_string(), fmt % args)


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(name)s %(message)s")
    if IDLE_SUSPEND_SECONDS > 0:
        threading.Thread(target=IDLE.run, daemon=True).start()
    ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
