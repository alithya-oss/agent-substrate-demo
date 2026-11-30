import json
import os
import tempfile
import unittest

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
        self.assertEqual(wf["spec"]["workflowTemplateRef"]["name"], "rolling-restart")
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


if __name__ == "__main__":
    unittest.main()
