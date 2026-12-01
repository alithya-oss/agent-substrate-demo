import http.client
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import kubeproxy


class Upstream(BaseHTTPRequestHandler):
    seen = []

    def _do(self):
        n = int(self.headers.get("Content-Length") or 0)
        Upstream.seen.append((self.command, self.path, self.headers.get("Authorization"), self.rfile.read(n)))
        code = 404 if "missing" in self.path else 200
        self.send_response(code)
        self.send_header("Content-Length", "2")
        self.end_headers()
        self.wfile.write(b"{}")

    do_GET = do_POST = do_PUT = _do

    def log_message(self, *args):
        pass


def serve(handler):
    srv = ThreadingHTTPServer(("127.0.0.1", 0), handler)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    return srv


CM = "/api/v1/namespaces/remediation/configmaps"
WF = "/apis/argoproj.io/v1alpha1/namespaces/remediation/workflows"
WT = "/apis/argoproj.io/v1alpha1/namespaces/remediation/workflowtemplates"


class AllowListTest(unittest.TestCase):
    def test_allowed(self):
        for method, path in [("GET", CM), ("POST", CM), ("GET", CM + "/incident-1-reasoning"),
                             ("PUT", CM + "/incident-1-reasoning"), ("GET", WF + "?labelSelector=app%3Dorders"),
                             ("POST", WF), ("GET", WF + "/remediate-x"), ("GET", WT),
                             ("GET", WT + "/rolling-restart")]:
            self.assertTrue(kubeproxy.allowed(method, path), (method, path))

    def test_denied(self):
        for method, path in [
            ("DELETE", CM + "/x"), ("PUT", WF + "/x"), ("POST", WT), ("DELETE", WF + "/x"),
            ("GET", "/api/v1/namespaces/shop/configmaps"), ("GET", "/api/v1/namespaces/remediation/secrets"),
            ("GET", "/api/v1/namespaces/remediation/secrets/x"), ("GET", "/api/v1/namespaces"),
            ("GET", CM + "?watch=true"), ("GET", CM + "/../../secrets"),
            ("GET", "/apis/apps/v1/namespaces/remediation/deployments"),
            ("GET", "/api/v1/namespaces/remediation/configmaps/x/status"),
        ]:
            self.assertFalse(kubeproxy.allowed(method, path), (method, path))


class ProxyTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.up = serve(Upstream)
        cls.proxy = serve(kubeproxy.Handler)
        kubeproxy.UPSTREAM = f"127.0.0.1:{cls.up.server_port}"

    @classmethod
    def tearDownClass(cls):
        cls.up.shutdown()
        cls.proxy.shutdown()
        kubeproxy.UPSTREAM = ""

    def setUp(self):
        Upstream.seen.clear()

    def request(self, method, path, body=None):
        conn = http.client.HTTPConnection("127.0.0.1", self.proxy.server_port, timeout=5)
        conn.request(method, path, body=body)
        return conn.getresponse().status

    def test_forwards_allowed_and_passes_status(self):
        self.assertEqual(self.request("POST", CM, b'{"x":1}'), 200)
        self.assertEqual(self.request("GET", CM + "/missing"), 404)
        self.assertEqual([s[:2] for s in Upstream.seen], [("POST", CM), ("GET", CM + "/missing")])

    def test_denied_never_reaches_upstream(self):
        self.assertEqual(self.request("DELETE", CM + "/x"), 403)
        self.assertEqual(self.request("GET", "/api/v1/namespaces/shop/configmaps"), 403)
        self.assertEqual(Upstream.seen, [])

    def test_healthz(self):
        self.assertEqual(self.request("GET", "/healthz"), 200)
        self.assertEqual(Upstream.seen, [])


if __name__ == "__main__":
    unittest.main()
