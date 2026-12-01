"""Alert receiver and remediation agent for the self-healing demo.

Flow for each firing Alertmanager alert:
  1. read the entity in the Backstage catalog (owner, dependencies, runbook),
  2. write the reasoning step by step to ConfigMap incident-<id>-reasoning,
  3. submit the pre-approved WorkflowTemplate with approval=required.

The decision is a fixed policy table, not an LLM. The agent never runs kubectl
commands: it only submits allow-listed Argo WorkflowTemplates.
"""
import hashlib
import json
import logging
import os
import signal
import ssl
import urllib.error
import urllib.request
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import yaml

log = logging.getLogger("agent")

PORT = int(os.environ.get("PORT", "8080"))
NAMESPACE = os.environ.get("WORKFLOW_NAMESPACE", "remediation")
ALLOWED_TARGET_NAMESPACES = set(os.environ.get("ALLOWED_TARGET_NAMESPACES", "shop").split(","))
CATALOG_URL = os.environ.get("CATALOG_URL", "")
CATALOG_TOKEN = os.environ.get("CATALOG_TOKEN", "")
CATALOG_FILE = os.environ.get("CATALOG_FILE", "")

# alertname -> pre-approved remediation. Anything else is only recorded.
POLICY = {
    "ServiceMemoryLeak": {"template": "rolling-restart", "approval": "required"},
}

SA_DIR = "/var/run/secrets/kubernetes.io/serviceaccount"


def now() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


class Kube:
    """Minimal in-cluster Kubernetes client (JSON over HTTPS, no dependency)."""

    def __init__(self) -> None:
        host = os.environ["KUBERNETES_SERVICE_HOST"]
        port = os.environ.get("KUBERNETES_SERVICE_PORT", "443")
        self.base = f"https://{host}:{port}"
        self.ctx = ssl.create_default_context(cafile=f"{SA_DIR}/ca.crt")

    def call(self, method: str, path: str, body: dict | None = None) -> dict | None:
        with open(f"{SA_DIR}/token", encoding="ascii") as fh:
            token = fh.read().strip()
        req = urllib.request.Request(
            self.base + path,
            method=method,
            data=json.dumps(body).encode() if body is not None else None,
            headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"},
        )
        try:
            with urllib.request.urlopen(req, context=self.ctx, timeout=10) as resp:
                return json.load(resp)
        except urllib.error.HTTPError as err:
            if err.code == 404:
                return None
            raise


def parse_entity_ref(ref: str) -> tuple[str, str, str]:
    kind, rest = ref.split(":", 1)
    namespace, name = rest.split("/", 1)
    return kind.lower(), namespace, name


def load_entity(ref: str) -> tuple[dict, str]:
    """Return (entity, source). Real Backstage first, local catalog file as fallback."""
    kind, namespace, name = parse_entity_ref(ref)
    if CATALOG_URL:
        try:
            headers = {"Authorization": f"Bearer {CATALOG_TOKEN}"} if CATALOG_TOKEN else {}
            url = f"{CATALOG_URL}/api/catalog/entities/by-name/{kind}/{namespace}/{name}"
            with urllib.request.urlopen(urllib.request.Request(url, headers=headers), timeout=5) as resp:
                return json.load(resp), "backstage"
        except (urllib.error.URLError, OSError, ValueError) as err:
            log.warning("catalog lookup failed (%s), falling back to file", err)
    if CATALOG_FILE:
        with open(CATALOG_FILE, encoding="utf-8") as fh:
            for doc in yaml.safe_load_all(fh):
                if doc and doc.get("kind", "").lower() == kind and doc["metadata"]["name"] == name:
                    return doc, "file"
    raise LookupError(f"entity {ref} not found")


def incident_id(alert: dict) -> str:
    raw = f"{alert.get('fingerprint', '')}{alert.get('startsAt', '')}"
    return "inc-" + hashlib.sha1(raw.encode(), usedforsecurity=False).hexdigest()[:8]


def selector_label(entity: dict, default_app: str) -> dict[str, str]:
    """Label targeted by argoworkflows.argoproj.io/workflow-selector (e.g. app=orders)."""
    sel = entity["metadata"].get("annotations", {}).get("argoworkflows.argoproj.io/workflow-selector", "")
    if "=" in sel:
        key, value = sel.split("=", 1)
        return {key.strip(): value.strip()}
    return {"app": default_app}


class Reasoning:
    """ConfigMap incident-<id>-reasoning, key reasoning.json (list of steps)."""

    def __init__(self, kube: Kube, inc: str, service: str) -> None:
        self.kube, self.inc, self.service = kube, inc, service
        self.name = f"incident-{inc}-reasoning"
        self.path = f"/api/v1/namespaces/{NAMESPACE}/configmaps"
        self.steps: list[dict] = []

    def _body(self) -> dict:
        return {
            "apiVersion": "v1",
            "kind": "ConfigMap",
            "metadata": {
                "name": self.name,
                "namespace": NAMESPACE,
                "labels": {"agent-substrate.io/incident": self.inc, "app": self.service},
            },
            "data": {"reasoning.json": json.dumps(self.steps, indent=1)},
        }

    def exists(self) -> bool:
        return self.kube.call("GET", f"{self.path}/{self.name}") is not None

    def add(self, step: str, text: str) -> None:
        first = not self.steps
        self.steps.append({"at": now(), "step": step, "text": text})
        log.info("%s %s: %s", self.inc, step, text)
        if first:
            self.kube.call("POST", self.path, self._body())
        else:
            self.kube.call("PUT", f"{self.path}/{self.name}", self._body())


def handle_alert(kube: Kube, alert: dict) -> str:
    """Process one alert. Returns the incident id, or a reason string when skipped."""
    labels, annotations = alert.get("labels", {}), alert.get("annotations", {})
    if alert.get("status") != "firing":
        return "skipped: not firing"
    ref = annotations.get("catalog_entity")
    if not ref:
        return "skipped: no catalog_entity annotation"

    inc = incident_id(alert)
    _, _, name = parse_entity_ref(ref)
    reasoning = Reasoning(kube, inc, name)
    if reasoning.exists():
        return f"{inc} (duplicate)"

    alertname = labels.get("alertname", "unknown")
    reasoning.add("diagnosis", f"Alert {alertname} ({labels.get('severity', 'n/a')}) fired for pod "
                  f"{labels.get('pod', '?')}: {annotations.get('summary', '')}")
    try:
        entity, source = load_entity(ref)
    except LookupError as err:
        reasoning.add("diagnosis", f"Catalog lookup failed: {err}. No automatic action.")
        return f"{inc} (no entity)"

    meta, spec = entity["metadata"], entity.get("spec", {})
    runbooks = [lk["url"] for lk in meta.get("links", []) if "runbook" in lk.get("title", "").lower()]
    reasoning.add(
        "diagnosis",
        f"Catalog ({source}): owner {spec.get('owner', 'unknown')}, "
        f"depends on {', '.join(spec.get('dependsOn', [])) or 'nothing'}, "
        f"runbook {runbooks[0] if runbooks else 'none'}.",
    )

    policy = POLICY.get(alertname)
    ns = meta.get("annotations", {}).get("backstage.io/kubernetes-namespace", "")
    deployment = meta.get("annotations", {}).get("backstage.io/kubernetes-id", name)
    if not policy or ns not in ALLOWED_TARGET_NAMESPACES:
        reasoning.add("strategy", f"No pre-approved remediation for {alertname} in namespace '{ns}'. "
                      "Escalating to the owner.")
        return f"{inc} (no policy)"

    reasoning.add(
        "strategy",
        f"Memory grows steadily until the container limit, which matches a leak. Restart "
        f"{deployment} with {policy['template']} (pre-approved, no data loss). The action restarts a "
        "production workload, so human approval is required.",
    )
    wf_labels = {
        **selector_label(entity, name),
        "agent-substrate.io/incident": inc,
        "agent-substrate.io/managed-by": "agent",
    }
    wf = kube.call("POST", f"/apis/argoproj.io/v1alpha1/namespaces/{NAMESPACE}/workflows", {
        "apiVersion": "argoproj.io/v1alpha1",
        "kind": "Workflow",
        "metadata": {"generateName": f"remediate-{name}-", "namespace": NAMESPACE, "labels": wf_labels,
                     "annotations": {"agent-substrate.io/reasoning": reasoning.name}},
        "spec": {
            "workflowTemplateRef": {"name": policy["template"]},
            "arguments": {"parameters": [
                {"name": "namespace", "value": ns},
                {"name": "deployment", "value": deployment},
                {"name": "approval", "value": policy["approval"]},
            ]},
        },
    })
    wf_name = (wf or {}).get("metadata", {}).get("name", "?")
    reasoning.add("action", f"Submitted workflow {wf_name} ({policy['template']}, approval={policy['approval']}). "
                  "Waiting at step human-approval.")
    return inc


def make_handler(kube: Kube):
    class Handler(BaseHTTPRequestHandler):
        def _reply(self, code: int, payload: dict) -> None:
            data = json.dumps(payload).encode()
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def do_GET(self) -> None:  # noqa: N802
            self._reply(200 if self.path == "/healthz" else 404, {"status": "ok"})

        def do_POST(self) -> None:  # noqa: N802
            if self.path != "/alert":
                self._reply(404, {"error": "not found"})
                return
            try:
                length = int(self.headers.get("Content-Length", "0"))
                if length > 1_000_000:
                    self._reply(413, {"error": "payload too large"})
                    return
                payload = json.loads(self.rfile.read(length))
                results = [handle_alert(kube, a) for a in payload.get("alerts", [])]
            except (ValueError, KeyError) as err:
                self._reply(400, {"error": str(err)})
                return
            except Exception:  # noqa: BLE001 - Alertmanager retries on 5xx
                log.exception("alert handling failed")
                self._reply(500, {"error": "internal error"})
                return
            self._reply(200, {"results": results})

        def log_message(self, fmt: str, *args: object) -> None:
            log.info(fmt, *args)

    return Handler


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, lambda *_: os._exit(0))  # PID 1: exit on pod deletion
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    ThreadingHTTPServer(("0.0.0.0", PORT), make_handler(Kube())).serve_forever()
