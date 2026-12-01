# Configure the agent LLM with Amazon Bedrock

The remediation agent decides in one of two modes, set by `AGENT_MODE`. This guide enables
the `llm` mode with Amazon Bedrock, from the AWS account to a rehearsal on kind. The
variables of the image are listed in
[`containers/agent/README.md`](https://github.com/alithya-oss/agent-substrate-demo/blob/main/containers/agent/README.md)
and are not repeated here.

## How the `llm` mode works

| | `policy` (default) | `llm` |
| --- | --- | --- |
| Who decides | Fixed table: `ServiceMemoryLeak` gives `rolling-restart` | Amazon Bedrock, Converse API |
| Choices | `rolling-restart` | `rolling-restart`, `collect-diagnostics`, `diagnose-and-restart`, or `none` (escalate to the owner) |
| On stage | Deterministic | Varies between runs |

In `llm` mode the agent sends the alert and the facts it read (catalog owner, `dependsOn`,
runbook, memory trend from Prometheus) in one Converse call. The call forces the tool
`decide_remediation` (`toolChoice`), so the answer is a structured decision:
`diagnosis`, `strategy` and `template`. The agent then checks the answer:

- `template` must be one of the three pre-approved WorkflowTemplates, or `none`.
- `diagnosis` and `strategy` must be non-empty text.
- The model must call the tool exactly once.

Any failure falls back to the `policy` table, and the reasoning says so, for example
`LLM unavailable (HTTP 403). Falling back to the policy table.` A failure is an HTTP error, a
timeout (20 s, `BEDROCK_TIMEOUT_SECONDS`), an answer without the tool call, or a template outside
the list.

The model cannot:

- run a command: the agent never runs `kubectl`, it only submits a WorkflowTemplate;
- change the approval level: it is fixed per template in the agent (`TEMPLATES` in
  `workspaces/agent/app/agent.py`), so a restart still stops at the `human-approval` step;
- pick another namespace: targets stay limited to `ALLOWED_TARGET_NAMESPACES` (`shop`);
- reach the cluster: the agent holds the credentials and the model only returns text.

The decision is written to ConfigMap `incident-<id>-reasoning`, the same one as in `policy`
mode, so the Backstage card does not change. Each decision step names its source:
`[policy]` or `[llm <model>, <input>+<output> tokens]`. The flow, with both branches, is the
[self-healing sequence diagram](../architecture/self-healing-flow.md).

## AWS prerequisites

The demo uses:

| Item | Value |
| --- | --- |
| Account | `106523918134`, profile `florianjudith-adm` (SSO) |
| Region | `ca-central-1` |
| Model | Claude Haiku 5.5, through the inference profile `ca.anthropic.claude-haiku-5-5` |
| Data location | The `ca.` profile routes to `ca-central-1` and `ca-west-1` only, so requests stay in Canada. The `us.` and `global.` profiles of the same model do not. |
| Identity | IAM user `agent-substrate-demo-bedrock`, tagged `project=agent-substrate-demo`, no console access |
| Credential | Bedrock API key with a 7-day lifetime |

The inline policy `bedrock-invoke-haiku-ca` grants only:

- `bedrock:InvokeModel` and `bedrock:InvokeModelWithResponseStream` on the inference profile
  and on the `anthropic.claude-haiku-5-5` foundation model in `ca-central-1` and `ca-west-1`;
- `bedrock:CallWithBearerToken` on `*`, which Bedrock API keys require.

There is no `bedrock:Converse` IAM action: the Converse API is authorized by
`bedrock:InvokeModel`. A key without `bedrock:CallWithBearerToken` is rejected even when the
invoke permission is present.

Model access: in this account the first Converse call worked with no console step. Check yours
with `task aws:test` (below). An `AccessDenied` that names the model means the account has no
access to it or the policy does not cover it.

## Credentials

The agent calls Bedrock with plain HTTPS and a bearer token, without an AWS SDK. No IAM access
key reaches the pod.

1. `task aws:key:rotate` writes `~/.config/agent-substrate-demo/bedrock.env`, mode `600`,
   outside the repository, with three keys: `AWS_REGION`, `BEDROCK_MODEL_ID` and
   `AWS_BEARER_TOKEN_BEDROCK`.
2. `workspaces/agent/scripts/up.sh` turns this file into the Secret
   `agent-demo/bedrock-credentials` and the pod loads it with `envFrom`. It stops with a message
   when the file or one of the three keys is missing. `BEDROCK_ENV_FILE` points to another file.
3. `AGENT_MODE=policy task agent:up` deletes the Secret.

Never commit the `.env` file or paste the key in an issue, a log or a command line. The Prek
hooks `detect-private-key` and `gitleaks` run on every commit, but they are a safety net.

## Step by step

Run from the repository root. Prerequisites: `task`, AWS CLI v2, an SSO session
(`aws sso login --profile florianjudith-adm`), Docker, kind, kubectl.

```bash
task aws:whoami        # identity; fails if the account is not 106523918134
task aws:up            # IAM user and policy, safe to re-run
task aws:key:rotate    # new 7-day key into the local .env file
task aws:test          # one Converse call with the key alone
task aws:status        # user, policy, keys and expiry, no secret
```

Then the agent, and a rehearsal:

```bash
AGENT_MODE=llm task agent:up                       # agent only, on an existing platform cluster
AGENT_MODE=llm task ate:up                         # or the whole demo on kind
ALERT=synthetic WAIT_FOR_LEAK=true task ate:run    # alert, reasoning, Approve on the card
```

`WAIT_FOR_LEAK=true` waits until Prometheus has two minutes of samples of the `orders` pod, so
the model sees a memory trend. Without it, the alert can arrive on a fresh pod with little
memory.

`task ate:run` prints the reasoning. In `llm` mode the decision step starts with
`[llm ca.anthropic.claude-haiku-5-5, <input>+<output> tokens]`. When it starts with
`[policy]`, preceded by `LLM unavailable (...)`, the agent fell back: see the table below.

To remove everything after the demo, `task aws:down` asks for a confirmation, then deletes the
user, its keys, its policy and the local file. It only acts on a user tagged
`project=agent-substrate-demo`.

## Troubleshooting

| Symptom in the reasoning or the logs | Cause | Action |
| --- | --- | --- |
| `LLM unavailable (HTTP 403). Falling back to the policy table.` | The key is invalid, expired or revoked, or the policy does not allow the model or `bedrock:CallWithBearerToken`. Bedrock answers 403 in each case. | `task aws:status` for the expiry, `task aws:test` from the workstation, then `task aws:key:rotate` and `AGENT_MODE=llm task agent:up` to reload the Secret. |
| `LLM unavailable (HTTP 400 ...)` | Bedrock rejected the request. The agent shows only the status code. For example, recent Claude models reject `temperature` (`` `temperature` is deprecated for this model``). The agent does not send it: do not add it to `inferenceConfig`. | Reproduce with the same body and read the response message. |
| `LLM unavailable (model chose a template outside the allow-list: '...')` | The model returned a template that is not one of the three. | None: the policy table decided. The unit test `test_template_outside_allow_list_falls_back_to_policy` covers it. |
| `LLM unavailable (timed out)` | No answer within `BEDROCK_TIMEOUT_SECONDS` (20 s). | Check the network from the pod. The policy table decided. |
| `LLM unavailable (Bedrock is not configured ...)` | The Secret is missing or the pod was not restarted after it changed. | `AGENT_MODE=llm task agent:up`. |
| `task ate:run` ends with `nothing to approve, orders left running` | The model chose the read-only `collect-diagnostics`, which has no approval step. Likely on a fresh pod. | Normal. Use `WAIT_FOR_LEAK=true` for a reproducible run. |
| `AGENT_MODE=llm needs <file>` or `<file> has no <KEY>` | The local `.env` file is missing or incomplete. | `task aws:key:rotate`. |

The key created for the demo expires on **2026-12-07 at 20:09, Montreal time** (2026-12-08
01:09 UTC). After that date every call falls back to `policy` with `HTTP 403`. Check
`task aws:status` the week before the demo and rotate if needed. `task aws:key:rotate` keeps the
previous key valid, and IAM allows two keys per user: use `REVOKE_OLD=true` once the Secret is
reloaded.

## Cost and security

- One decision is about 1,300 input tokens and 300 output tokens, and Bedrock answers in about
  2 seconds. These values come from the reasoning of the kind rehearsals, not from a load test.
  The agent makes one call per new alert, never more: a repeated alert (same fingerprint and
  start) creates no second workflow.
- The key is limited to one model and expires after 7 days. Revoke it earlier with
  `aws iam delete-service-specific-credential`, or remove everything with `task aws:down`.
- Alert and catalog text reaches the model as data: the system prompt tells it so, and the
  allow-list, the approval level and the namespace check are enforced by the agent, not by the
  prompt.
- A possible hardening, not implemented: send the Bedrock traffic of the agent through an egress
  gateway of the Agent Substrate so that only that host is reachable.

## What was verified

| Statement | Checked by |
| --- | --- |
| Converse works with the key alone on `ca.anthropic.claude-haiku-5-5` in `ca-central-1` | `task aws:test`, real call |
| A model outside the policy is refused (`HTTP 403`) and an invalid key gives `HTTP 403` | Real calls with `curl` |
| `temperature` is rejected by this model (`HTTP 400`, `` `temperature` is deprecated for this model``) | Real call with `curl` |
| Fallback on timeout, HTTP error, answer outside the list, and no tool call; the token never reaches the reasoning | Unit tests of the agent (`task agent:unit`, fake Bedrock client) |
| Rehearsal on kind in `llm` mode | Reported in `.task/ate/README.md` (4 runs, `diagnose-and-restart` each time). Read, not repeated for this page. |
| Token volume and 2 s latency | Read from the reasoning of those rehearsals |
| Expired key behavior (`HTTP 403`) | Deduced from the invalid-key response, not tested with a real expired key |
