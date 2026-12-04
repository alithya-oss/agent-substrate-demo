import http.client
import json
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import relay


class Router(BaseHTTPRequestHandler):
    seen = []
    status = 200

    def do_POST(self):  # noqa: N802
        body = self.rfile.read(int(self.headers["Content-Length"]))
        Router.seen.append((self.path, self.headers.get("ate-target-actor"), body))
        out = json.dumps({"incident": "inc-1"}).encode()
        self.send_response(Router.status)
        self.send_header("Content-Length", str(len(out)))
        self.end_headers()
        self.wfile.write(out)

    def log_message(self, *args):
        pass


def serve(handler):
    srv = ThreadingHTTPServer(("127.0.0.1", 0), handler)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    return srv


class RelayTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.router = serve(Router)
        cls.relay = serve(relay.Handler)
        relay.ROUTER_URL = f"http://127.0.0.1:{cls.router.server_port}"
        relay.ACTOR_TARGET = "agent-demo/alert-receiver"

    @classmethod
    def tearDownClass(cls):
        cls.router.shutdown()
        cls.relay.shutdown()

    def setUp(self):
        Router.seen.clear()
        Router.status = 200

    def request(self, method, path, body=None, headers=None):
        conn = http.client.HTTPConnection("127.0.0.1", self.relay.server_port, timeout=5)
        conn.request(method, path, body=body, headers=headers or {})
        resp = conn.getresponse()
        return resp.status, resp.read()

    def test_forwards_alert_with_configured_target(self):
        status, body = self.request("POST", "/alert", b'{"a":1}', {"ate-target-actor": "evil/other"})
        self.assertEqual(status, 200)
        self.assertEqual(json.loads(body), {"incident": "inc-1"})
        self.assertEqual(Router.seen, [("/alert", "agent-demo/alert-receiver", b'{"a":1}')])

    def test_relays_server_errors(self):
        Router.status = 503
        self.assertEqual(self.request("POST", "/alert", b"{}")[0], 503)

    def test_healthz_does_not_reach_router(self):
        self.assertEqual(self.request("GET", "/healthz")[0], 200)
        self.assertEqual(Router.seen, [])

    def test_other_paths_rejected(self):
        self.assertEqual(self.request("POST", "/other", b"{}")[0], 404)
        self.assertEqual(self.request("GET", "/alert")[0], 404)
        self.assertEqual(Router.seen, [])

    def test_body_limit(self):
        # Declare the size without sending the body: the relay answers 413 from the header and
        # closes, so sending 1 MB would race with the close (BrokenPipeError on CI).
        conn = http.client.HTTPConnection("127.0.0.1", self.relay.server_port, timeout=5)
        conn.putrequest("POST", "/alert")
        conn.putheader("Content-Length", str(relay.MAX_BODY + 1))
        conn.endheaders()
        self.assertEqual(conn.getresponse().status, 413)
        conn.close()
        self.assertEqual(Router.seen, [])

    def test_forwarded_alert_restarts_the_idle_delay(self):
        now = [0.0]
        calls = []
        old, relay.IDLE = relay.IDLE, relay.IdleSuspender(suspend=lambda: calls.append(1), clock=lambda: now[0])
        try:
            self.assertEqual(self.request("POST", "/alert", b"{}")[0], 200)
            now[0] = relay.IDLE_SUSPEND_SECONDS
            self.assertTrue(relay.IDLE.tick())
        finally:
            relay.IDLE = old
        self.assertEqual(calls, [1])

    def test_router_down_gives_502(self):
        old = relay.ROUTER_URL
        relay.ROUTER_URL = "http://127.0.0.1:1"
        try:
            self.assertEqual(self.request("POST", "/alert", b"{}")[0], 502)
        finally:
            relay.ROUTER_URL = old


if __name__ == "__main__":
    unittest.main()


class SuspendRequestTest(unittest.TestCase):
    def test_encoding(self):
        # actor=1 { atespace=1 "agent-demo", name=2 "alert-receiver" }
        inner = b"\x0a\x0aagent-demo" + b"\x12\x0ealert-receiver"
        self.assertEqual(relay.suspend_request("agent-demo/alert-receiver"), b"\x0a" + bytes([len(inner)]) + inner)

    def test_long_field_uses_varint_length(self):
        self.assertEqual(relay._field(1, b"x" * 200)[:3], b"\x0a\xc8\x01")

    def test_split_bundle(self):
        label = b"EC " + b"PRIVATE KEY"  # split so that secret scanners do not flag a fake key
        key = b"-----BEGIN " + label + b"-----\nAAA\n-----END " + label + b"-----"
        chain = b"-----BEGIN CERTIFICATE-----\nBBB\n-----END CERTIFICATE-----\n"
        self.assertEqual(relay._split_bundle(key + b"\n" + chain), (key + b"\n", chain))


class IdleSuspenderTest(unittest.TestCase):
    def setUp(self):
        self.now = 0.0
        self.calls = 0
        self.fail = False
        self.old = relay.IDLE_SUSPEND_SECONDS
        relay.IDLE_SUSPEND_SECONDS = 600

        def suspend():
            self.calls += 1
            if self.fail:
                raise OSError("api down")

        self.idle = relay.IdleSuspender(suspend=suspend, clock=lambda: self.now)

    def tearDown(self):
        relay.IDLE_SUSPEND_SECONDS = self.old

    def alert(self):
        self.idle.alert_started()
        self.idle.alert_finished()

    def test_nothing_before_the_first_alert(self):
        self.now = 10_000
        self.assertFalse(self.idle.tick())
        self.assertEqual(self.calls, 0)

    def test_suspends_once_after_the_delay(self):
        self.alert()
        self.now = 599
        self.assertFalse(self.idle.tick())
        self.now = 600
        self.assertTrue(self.idle.tick())
        self.now = 2000
        self.assertFalse(self.idle.tick())
        self.assertEqual(self.calls, 1)

    def test_new_alert_restarts_the_delay(self):
        self.alert()
        self.now = 500
        self.alert()
        self.now = 900
        self.assertFalse(self.idle.tick())
        self.now = 1100
        self.assertTrue(self.idle.tick())

    def test_not_while_an_alert_is_in_flight(self):
        self.idle.alert_started()
        self.now = 5000
        self.assertFalse(self.idle.tick())
        self.idle.alert_finished()
        self.now = 5600
        self.assertTrue(self.idle.tick())

    def test_failure_is_retried(self):
        self.alert()
        self.now = 600
        self.fail = True
        self.assertFalse(self.idle.tick())
        self.fail = False
        self.assertTrue(self.idle.tick())
        self.assertEqual(self.calls, 2)

    def test_zero_disables(self):
        relay.IDLE_SUSPEND_SECONDS = 0
        self.alert()
        self.now = 10_000
        self.assertFalse(self.idle.tick())
