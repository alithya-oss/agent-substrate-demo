import json
import os
import tempfile
import urllib.error
import unittest
import unittest.mock

os.environ.setdefault("ALLOWED_TARGET_NAMESPACES", "shop")
import agent  # noqa: E402

CATALOG = """
apiVersion: backstage.io/v1alpha1
kind: Component
metadata:
  name: orders
  annotations:
    backstage.io/kubernetes-id: orders
    backstage.io/kubernetes-namespace: shop
    argoworkflows.argoproj.io/workflow-selector: app=orders
  links:
    - {url: https://example.test/runbook, title: Runbook}
spec:
  owner: group:default/platform-team
  dependsOn: [component:default/catalog, component:default/payments]
"""

ALERT = {
    "status": "firing",
    "fingerprint": "abc",
    "startsAt": "2026-01-01T00:00:00Z",
    "labels": {"alertname": "ServiceMemoryLeak", "severity": "critical", "pod": "orders-1"},
    "annotations": {"summary": "high memory", "catalog_entity": "component:default/orders"},
}


class FakeKube:
    def __init__(self):
        self.objects = {}
        self.workflows = []

    def call(self, method, path, body=None):
        if path.endswith("/workflows"):
            self.workflows.append(body)
            return {"metadata": {"name": "remediate-orders-x"}}
        if method == "GET":
            return self.objects.get(path)
        if method == "POST":
            self.objects[f"{path}/{body['metadata']['name']}"] = body
            return body
        self.objects[path] = body
        return body

    def reasoning(self):
        (cm,) = self.objects.values()
        return json.loads(cm["data"]["reasoning.json"])


class AgentTest(unittest.TestCase):
    def setUp(self):
        f = tempfile.NamedTemporaryFile("w", suffix=".yaml", delete=False)
        f.write(CATALOG)
        f.close()
        self.addCleanup(os.unlink, f.name)
        agent.CATALOG_FILE, agent.CATALOG_URL = f.name, ""
        self.kube = FakeKube()

    def test_submits_labelled_suspended_remediation(self):
        inc = agent.handle_alert(self.kube, ALERT)
        self.assertRegex(inc, r"^inc-[0-9a-f]{8}$")
        (wf,) = self.kube.workflows
        self.assertEqual(wf["metadata"]["labels"]["app"], "orders")
        self.assertEqual(wf["spec"]["workflowTemplateRef"]["name"], "diagnose-and-restart")
        params = {p["name"]: p["value"] for p in wf["spec"]["arguments"]["parameters"]}
        self.assertEqual(params, {"namespace": "shop", "deployment": "orders", "approval": "required"})
        steps = self.kube.reasoning()
        self.assertEqual([s["step"] for s in steps], ["diagnosis", "diagnosis", "strategy", "action"])
        self.assertIn("platform-team", steps[1]["text"])
        self.assertIn("https://example.test/runbook", steps[1]["text"])

    def test_duplicate_alert_is_ignored(self):
        agent.handle_alert(self.kube, ALERT)
        self.assertIn("duplicate", agent.handle_alert(self.kube, ALERT))
        self.assertEqual(len(self.kube.workflows), 1)

    def test_resolved_alert_is_skipped(self):
        self.assertIn("skipped", agent.handle_alert(self.kube, {**ALERT, "status": "resolved"}))
        self.assertEqual(self.kube.workflows, [])

    def test_unknown_alert_has_no_action(self):
        alert = {**ALERT, "labels": {**ALERT["labels"], "alertname": "Other"}}
        agent.handle_alert(self.kube, alert)
        self.assertEqual(self.kube.workflows, [])

    def test_namespace_outside_allowlist_is_refused(self):
        agent.ALLOWED_TARGET_NAMESPACES = {"other"}
        self.addCleanup(setattr, agent, "ALLOWED_TARGET_NAMESPACES", {"shop"})
        agent.handle_alert(self.kube, ALERT)
        self.assertEqual(self.kube.workflows, [])


def tool_answer(template, diagnosis="Heap grows linearly.", strategy="Restart to free memory."):
    return {"output": {"message": {"content": [{"toolUse": {
        "name": "decide_remediation", "toolUseId": "t1",
        "input": {"template": template, "diagnosis": diagnosis, "strategy": strategy}}}]}},
        "usage": {"inputTokens": 400, "outputTokens": 80}}


class LlmModeTest(unittest.TestCase):
    """Bedrock is replaced by a fake `converse`; nothing leaves the process."""

    def setUp(self):
        f = tempfile.NamedTemporaryFile("w", suffix=".yaml", delete=False)
        f.write(CATALOG)
        f.close()
        self.addCleanup(os.unlink, f.name)
        agent.CATALOG_FILE, agent.CATALOG_URL = f.name, ""
        self.kube = FakeKube()
        self.calls = []
        saved = (agent.AGENT_MODE, agent.BEDROCK_REGION, agent.BEDROCK_MODEL_ID, agent.BEDROCK_TOKEN, agent.converse)
        self.addCleanup(self._restore, saved)
        agent.AGENT_MODE, agent.BEDROCK_REGION = "llm", "ca-central-1"
        agent.BEDROCK_MODEL_ID, agent.BEDROCK_TOKEN = "ca.test-model", "not-a-real-token"

    @staticmethod
    def _restore(saved):
        agent.AGENT_MODE, agent.BEDROCK_REGION, agent.BEDROCK_MODEL_ID, agent.BEDROCK_TOKEN, agent.converse = saved

    def fake(self, answer=None, error=None):
        def call(payload):
            self.calls.append(payload)
            if error:
                raise error
            return answer
        agent.converse = call

    def params(self):
        (wf,) = self.kube.workflows
        return wf["spec"]["workflowTemplateRef"]["name"], {p["name"]: p["value"] for p in wf["spec"]["arguments"]["parameters"]}

    def test_llm_restart_keeps_human_approval(self):
        self.fake(tool_answer("rolling-restart"))
        agent.handle_alert(self.kube, ALERT)
        template, params = self.params()
        self.assertEqual(template, "rolling-restart")
        self.assertEqual(params["approval"], "required")
        steps = self.kube.reasoning()
        self.assertIn("[llm ca.test-model, 400+80 tokens] Heap grows linearly.", [s["text"] for s in steps])
        # The prompt carries the catalog facts and forces the tool.
        (payload,) = self.calls
        self.assertIn("group:default/platform-team", payload["messages"][0]["content"][0]["text"])
        self.assertEqual(payload["toolConfig"]["toolChoice"], {"tool": {"name": "decide_remediation"}})

    def test_llm_diagnostics_has_no_approval_parameter(self):
        self.fake(tool_answer("collect-diagnostics"))
        agent.handle_alert(self.kube, ALERT)
        template, params = self.params()
        self.assertEqual(template, "collect-diagnostics")
        self.assertNotIn("approval", params)

    def test_llm_none_escalates(self):
        self.fake(tool_answer("none"))
        self.assertIn("escalated", agent.handle_alert(self.kube, ALERT))
        self.assertEqual(self.kube.workflows, [])

    def test_template_outside_allow_list_falls_back_to_policy(self):
        self.fake(tool_answer("delete-namespace"))
        agent.handle_alert(self.kube, ALERT)
        template, params = self.params()
        self.assertEqual((template, params["approval"]), ("diagnose-and-restart", "required"))
        texts = [s["text"] for s in self.kube.reasoning()]
        self.assertTrue(any("outside the allow-list" in t and "policy table" in t for t in texts))

    def test_no_tool_call_falls_back(self):
        self.fake({"output": {"message": {"content": [{"text": "restart it"}]}}})
        agent.handle_alert(self.kube, ALERT)
        self.assertEqual(self.params()[0], "diagnose-and-restart")

    def test_timeout_falls_back(self):
        self.fake(error=TimeoutError("timed out"))
        agent.handle_alert(self.kube, ALERT)
        texts = [s["text"] for s in self.kube.reasoning()]
        self.assertTrue(any(t.startswith("LLM unavailable (timed out)") for t in texts))
        self.assertTrue(any(t.startswith("[policy]") for t in texts))

    def test_http_error_falls_back_without_leaking_token(self):
        import urllib.error
        self.fake(error=urllib.error.HTTPError("https://x", 403, "Forbidden", {}, None))
        agent.handle_alert(self.kube, ALERT)
        dump = json.dumps(self.kube.reasoning())
        self.assertIn("LLM unavailable (HTTP 403)", dump)
        self.assertNotIn("not-a-real-token", dump)

    def test_memory_trend_goes_to_reasoning_and_prompt(self):
        values = {"now": 92.0, "2m ago": 31.5, "limit": 128.0, "restarts": 1.0}
        def scalar(q):
            if "offset 2m" in q:
                return values["2m ago"] * 2**20 / 2**20
            if "resource_limits" in q:
                return values["limit"]
            if "restarts" in q:
                return values["restarts"]
            return values["now"]
        saved = (agent.prom_scalar, agent.PROMETHEUS_URL)
        self.addCleanup(lambda: (setattr(agent, "prom_scalar", saved[0]), setattr(agent, "PROMETHEUS_URL", saved[1])))
        agent.prom_scalar, agent.PROMETHEUS_URL = scalar, "http://prometheus.test"
        self.fake(tool_answer("rolling-restart"))
        agent.handle_alert(self.kube, ALERT)
        texts = [s["text"] for s in self.kube.reasoning()]
        self.assertIn("Prometheus: working set 31.5 MiB 2 min ago, 92.0 MiB now, limit 128.0 MiB, 1 restart(s).", texts)
        self.assertIn('"working_set_mib_now": 92.0', self.calls[0]["messages"][0]["content"][0]["text"])

    def test_missing_configuration_falls_back_without_call(self):
        agent.BEDROCK_TOKEN = ""
        self.fake(tool_answer("rolling-restart"))
        agent.handle_alert(self.kube, ALERT)
        self.assertEqual(self.calls, [])
        self.assertEqual(self.params()[0], "diagnose-and-restart")


class ConflictKube(FakeKube):
    """The ConfigMap POST answers 409, as when a second delivery of the same alert wins the race."""

    def call(self, method, path, body=None):
        if method == "POST" and path.endswith("/configmaps"):
            raise urllib.error.HTTPError("https://kube", 409, "AlreadyExists", {}, None)
        return super().call(method, path, body)


class ResilienceTest(unittest.TestCase):
    def setUp(self):
        f = tempfile.NamedTemporaryFile("w", suffix=".yaml", delete=False)
        f.write(CATALOG)
        f.close()
        self.addCleanup(os.unlink, f.name)
        agent.CATALOG_FILE, agent.CATALOG_URL = f.name, ""
        self.kube = FakeKube()

    def test_concurrent_delivery_is_a_duplicate_not_an_error(self):
        kube = ConflictKube()
        self.assertIn("duplicate", agent.handle_alert(kube, ALERT))
        self.assertEqual(kube.workflows, [])

    def test_resolved_alert_closes_the_incident(self):
        agent.handle_alert(self.kube, ALERT)
        self.assertIn("(resolved)", agent.handle_alert(self.kube, {**ALERT, "status": "resolved"}))
        steps = self.kube.reasoning()
        self.assertEqual(steps[-1]["step"], "resolution")
        self.assertEqual(len(self.kube.workflows), 1)
        # A second resolved notification adds nothing.
        self.assertIn("already resolved", agent.handle_alert(self.kube, {**ALERT, "status": "resolved"}))
        self.assertEqual(len(self.kube.reasoning()), len(steps))

    def test_resolved_alert_without_incident_is_ignored(self):
        self.assertIn("no incident", agent.handle_alert(self.kube, {**ALERT, "status": "resolved"}))
        self.assertEqual(self.kube.objects, {})


class ActiveWorkflowGuardTest(unittest.TestCase):
    def setUp(self):
        f = tempfile.NamedTemporaryFile("w", suffix=".yaml", delete=False)
        f.write(CATALOG)
        f.close()
        self.addCleanup(os.unlink, f.name)
        agent.CATALOG_FILE, agent.CATALOG_URL = f.name, ""
        self.addCleanup(setattr, agent, "ACTIVE_WORKFLOW_GUARD", agent.ACTIVE_WORKFLOW_GUARD)

    def kube_with(self, phase):
        kube = FakeKube()
        listing = {"items": [{"metadata": {"name": "remediate-orders-old"}, "status": {"phase": phase}}]}
        base = kube.call
        kube.call = lambda m, p, b=None: listing if m == "GET" and "labelSelector" in p else base(m, p, b)
        return kube

    def test_guard_off_by_default_keeps_existing_behaviour(self):
        self.assertFalse(agent.ACTIVE_WORKFLOW_GUARD)
        kube = self.kube_with("Running")
        agent.handle_alert(kube, ALERT)
        self.assertEqual(len(kube.workflows), 1)

    def test_guard_on_skips_while_a_workflow_is_running(self):
        agent.ACTIVE_WORKFLOW_GUARD = True
        kube = self.kube_with("Running")
        self.assertIn("already active", agent.handle_alert(kube, ALERT))
        self.assertEqual(kube.workflows, [])
        self.assertIn("remediate-orders-old", kube.reasoning()[-1]["text"])

    def test_guard_on_ignores_finished_workflows(self):
        agent.ACTIVE_WORKFLOW_GUARD = True
        kube = self.kube_with("Succeeded")
        agent.handle_alert(kube, ALERT)
        self.assertEqual(len(kube.workflows), 1)


class KubeOverrideTest(unittest.TestCase):
    """KUBE_API_URL (actor mode): plain HTTP to agent-kube-apiserver-proxy, no token, no CA."""

    @classmethod
    def setUpClass(cls):
        import threading
        from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

        outer = cls
        cls.seen = []

        class Handler(BaseHTTPRequestHandler):
            def _do(self):
                outer.seen.append((self.command, self.path, self.headers.get("Authorization")))
                code = {"/missing": 404, "/dup": 409}.get(self.path, 200)
                self.send_response(code)
                self.send_header("Content-Length", "2")
                self.end_headers()
                self.wfile.write(b"{}")

            do_GET = do_POST = _do

            def log_message(self, *args):
                pass

        cls.srv = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        threading.Thread(target=cls.srv.serve_forever, daemon=True).start()

    @classmethod
    def tearDownClass(cls):
        cls.srv.shutdown()

    def setUp(self):
        self.seen.clear()
        os.environ["KUBE_API_URL"] = f"http://127.0.0.1:{self.srv.server_port}/"
        self.addCleanup(os.environ.pop, "KUBE_API_URL", None)

    def test_no_authorization_header(self):
        kube = agent.Kube()
        self.assertEqual(kube.call("GET", "/ok"), {})
        self.assertEqual(self.seen, [("GET", "/ok", None)])

    def test_404_returns_none(self):
        self.assertIsNone(agent.Kube().call("GET", "/missing"))

    def test_409_still_raises(self):
        with self.assertRaises(urllib.error.HTTPError) as ctx:
            agent.Kube().call("POST", "/dup", {})
        self.assertEqual(ctx.exception.code, 409)

    def test_default_path_needs_in_cluster_env(self):
        os.environ.pop("KUBE_API_URL")
        with unittest.mock.patch.dict(os.environ, {}, clear=False):
            os.environ.pop("KUBERNETES_SERVICE_HOST", None)
            with self.assertRaises(KeyError):
                agent.Kube()


if __name__ == "__main__":
    unittest.main()
