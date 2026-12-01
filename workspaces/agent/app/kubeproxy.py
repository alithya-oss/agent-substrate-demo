"""Narrow Kubernetes API proxy for the agent actor (actor mode).

The actor has no ServiceAccount token and the egress gateway cannot validate the API server
certificate, so the actor sends plain HTTP here (through the egress gateway). This proxy keeps
the token, allows only what the agent needs in one namespace and forwards over TLS:
  configmaps  GET (item, list), POST, PUT (item)
  workflows   GET (item, list), POST
  workflowtemplates  GET (item, list)
Everything else, including watch requests, answers 403.
"""
import http.client
import logging
import os
import re
import ssl
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlsplit

log = logging.getLogger("kubeproxy")
PORT = int(os.environ.get("PORT", "8081"))
NAMESPACE = os.environ.get("WORKFLOW_NAMESPACE", "remediation")
SA_DIR = os.environ.get("SA_DIR", "/var/run/secrets/kubernetes.io/serviceaccount")
UPSTREAM = os.environ.get("KUBE_UPSTREAM", "")  # host:port, tests only; empty = in-cluster API server
MAX_BODY = 1_000_000
_NAME = r"[a-z0-9]([-a-z0-9.]*[a-z0-9])?"


def rules(ns: str) -> list[tuple[re.Pattern, frozenset]]:
    ns = re.escape(ns)
    table = [
        (rf"/api/v1/namespaces/{ns}/configmaps", {"GET", "POST"}),
        (rf"/api/v1/namespaces/{ns}/configmaps/{_NAME}", {"GET", "PUT"}),
        (rf"/apis/argoproj\.io/v1alpha1/namespaces/{ns}/workflows", {"GET", "POST"}),
        (rf"/apis/argoproj\.io/v1alpha1/namespaces/{ns}/workflows/{_NAME}", {"GET"}),
        (rf"/apis/argoproj\.io/v1alpha1/namespaces/{ns}/workflowtemplates", {"GET"}),
        (rf"/apis/argoproj\.io/v1alpha1/namespaces/{ns}/workflowtemplates/{_NAME}", {"GET"}),
    ]
    return [(re.compile(pattern + r"\Z"), frozenset(methods)) for pattern, methods in table]


def allowed(method: str, target: str, ns: str = NAMESPACE) -> bool:
    parts = urlsplit(target)
    query = parse_qs(parts.query)
    if "watch" in query or "follow" in query:
        return False
    return any(rx.match(parts.path) and method in methods for rx, methods in rules(ns))


def upstream_connection() -> tuple[http.client.HTTPConnection, dict[str, str]]:
    if UPSTREAM:
        host, _, port = UPSTREAM.partition(":")
        return http.client.HTTPConnection(host, int(port), timeout=10), {}
    with open(f"{SA_DIR}/token", encoding="ascii") as fh:
        token = fh.read().strip()
    ctx = ssl.create_default_context(cafile=f"{SA_DIR}/ca.crt")
    conn = http.client.HTTPSConnection(
        os.environ["KUBERNETES_SERVICE_HOST"], int(os.environ.get("KUBERNETES_SERVICE_PORT", "443")),
        context=ctx, timeout=10)
    return conn, {"Authorization": f"Bearer {token}"}


class Handler(BaseHTTPRequestHandler):
    def _reply(self, code: int, body: bytes = b"", ctype: str = "application/json") -> None:
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _handle(self) -> None:
        if self.command == "GET" and self.path == "/healthz":
            return self._reply(200, b"ok", "text/plain")
        if not allowed(self.command, self.path):
            log.warning("denied %s %s", self.command, urlsplit(self.path).path)
            return self._reply(403, b'{"error":"forbidden"}')
        length = int(self.headers.get("Content-Length") or 0)
        if length > MAX_BODY:
            return self._reply(413, b'{"error":"too large"}')
        data = self.rfile.read(length) if length else None
        try:
            conn, auth = upstream_connection()
            headers = {"Content-Type": "application/json", **auth}
            conn.request(self.command, self.path, body=data, headers=headers)
            resp = conn.getresponse()
            self._reply(resp.status, resp.read(), resp.getheader("Content-Type") or "application/json")
            conn.close()
        except (OSError, http.client.HTTPException) as err:
            log.error("upstream error: %s", err)
            self._reply(502, b'{"error":"upstream"}')

    do_GET = do_POST = do_PUT = do_DELETE = do_PATCH = _handle

    def log_message(self, fmt: str, *args) -> None:
        log.info("%s %s", self.address_string(), fmt % args)


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(name)s %(message)s")
    ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
