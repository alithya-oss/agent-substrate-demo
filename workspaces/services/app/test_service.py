import threading
import unittest
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer

import service


def _get(port: int, path: str) -> int:
    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{port}{path}", timeout=3) as r:
            return r.status
    except urllib.error.HTTPError as e:
        return e.code


def _post(port: int, path: str) -> int:
    req = urllib.request.Request(f"http://127.0.0.1:{port}{path}", method="POST")
    try:
        with urllib.request.urlopen(req, timeout=3) as r:
            return r.status
    except urllib.error.HTTPError as e:
        return e.code


class Helpers(unittest.TestCase):
    def test_ballast_follows_rate(self):
        self.assertEqual(service._ballast_mib(20, 4), 80)
        self.assertEqual(service._ballast_mib(0, 4), 0)
        self.assertEqual(service._ballast_mib(20, 0), 0)

    def test_rate_uses_window(self):
        service._stamps.clear()
        service._stamps.extend([100.0] * 5 + [109.0] * 20)
        self.assertEqual(service._rate(110.0), 2.5)
        self.assertEqual(service._rate(125.0), 0.0)

    def test_metrics_have_code_label(self):
        service._requests.clear()
        service._requests.update({200: 3, 503: 1})
        body = service._metrics()
        self.assertIn(f'demo_http_requests_total{{service="{service.NAME}",code="200"}} 3', body)
        self.assertIn('code="503"} 1', body)


class Server(unittest.TestCase):
    def setUp(self):
        service._requests.clear()
        service._degraded = False
        self.saved = (service.FAULT_ENDPOINT, service.UPSTREAM_URL)
        self.httpd = ThreadingHTTPServer(("127.0.0.1", 0), service.Handler)
        self.port = self.httpd.server_address[1]
        threading.Thread(target=self.httpd.serve_forever, daemon=True).start()

    def tearDown(self):
        self.httpd.shutdown()
        self.httpd.server_close()
        service.FAULT_ENDPOINT, service.UPSTREAM_URL = self.saved
        service._degraded = False

    def test_defaults_ok_and_health_not_counted(self):
        self.assertEqual(_get(self.port, "/healthz"), 200)
        self.assertEqual(_get(self.port, "/metrics"), 200)
        self.assertEqual(_get(self.port, "/"), 200)
        self.assertEqual(service._requests, {200: 1})

    def test_fault_endpoint_off_by_default(self):
        service.FAULT_ENDPOINT = False
        self.assertEqual(_post(self.port, "/fault"), 404)
        self.assertEqual(_get(self.port, "/"), 200)

    def test_fault_degrades_and_clears(self):
        service.FAULT_ENDPOINT = True
        self.assertEqual(_post(self.port, "/fault"), 200)
        self.assertEqual(_get(self.port, "/"), 503)
        self.assertEqual(_get(self.port, "/healthz"), 200)
        self.assertEqual(service._requests, {503: 1})
        self.assertEqual(_post(self.port, "/fault/clear"), 200)
        self.assertEqual(_get(self.port, "/"), 200)

    def test_upstream_failure_gives_502(self):
        service.UPSTREAM_URL = "http://127.0.0.1:1/"
        self.assertEqual(_get(self.port, "/"), 502)
        self.assertEqual(service._requests, {502: 1})

    def test_upstream_healthy_gives_200(self):
        service.UPSTREAM_URL = f"http://127.0.0.1:{self.port}/healthz"
        self.assertEqual(_get(self.port, "/"), 200)


if __name__ == "__main__":
    unittest.main()
