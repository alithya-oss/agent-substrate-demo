"""Alert relay for the agent actor (actor mode).

Alertmanager cannot present a client certificate or set the ate-target-actor header, so it posts
to this relay. The relay forwards POST /alert to the atenet-router over mTLS (pod identity
certificate) with the target actor taken from its own configuration, never from the caller.
The router wakes the suspended actor and the actor's answer is passed back unchanged, so
Alertmanager retries on 5xx.
"""
import http.client
import logging
import os
import ssl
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

    def log_message(self, fmt: str, *args) -> None:
        log.debug("%s %s", self.address_string(), fmt % args)


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(name)s %(message)s")
    ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
