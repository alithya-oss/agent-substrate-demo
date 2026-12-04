# Configure the agent LLM with Amazon Bedrock

This runbook enables the `llm` decision mode of the remediation agent with Amazon Bedrock. It
covers the AWS setup, the credentials, a rehearsal on kind, key rotation, and cleanup. It is
for the person who prepares and runs the demo. The image variables are in
[`workspaces/agent/containers/agent/README.md`](https://github.com/alithya-oss/agent-substrate-demo/blob/main/workspaces/agent/containers/agent/README.md)
and are not repeated here.

The agent has two modes, set by `AGENT_MODE`:

| | `policy` (default) | `llm` |
| --- | --- | --- |
| Who decides | Fixed table: `ServiceMemoryLeak` gives `diagnose-and-restart` | Amazon Bedrock, Converse API |
| Choices | `rolling-restart` | `rolling-restart`, `collect-diagnostics`, `diagnose-and-restart`, `scale-out`, `rollout-undo`, or `none` to escalate to the owner |
| On stage | Deterministic | Varies between runs |

When the `llm` mode fails for any reason, the agent decides with the `policy` table and says
so in its reasoning. The demo keeps working without Bedrock.

## TL;DR

Run from the repository root. Prerequisites: `task`, AWS CLI v2, Docker, kind, kubectl, the
file `~/.config/agent-substrate-demo/aws.env` (see [Procedures](#procedures)), and an SSO
session (`aws sso login --profile <SSO profile>`).

```bash
task aws:whoami        # identity; fails if the account is not EXPECTED_ACCOUNT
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

In `llm` mode the decision step of the reasoning starts with
`[llm ca.anthropic.claude-haiku-5-5, <input>+<output> tokens]`. After the demo, run
`task aws:down`.

## Roles and responsibilities

- **Demo operator:** creates the IAM user and the key, rotates the key before it expires,
  runs the rehearsal, and removes the AWS resources after the demo.
- **Remediation agent:** sends the alert facts to Bedrock, checks the answer, and submits a
  pre-approved WorkflowTemplate. It holds the credentials. The model only returns text.
- **Approver:** approves or cancels the restart on the Backstage card, in both modes.

### Contacts

- **Demo operator:** this repository has no contact address for the demo team. Add one here.

### Permissions

- AWS: an SSO session on the demo account. The tasks create an IAM user, put its inline
  policy, and create and delete its API keys. The SSO profile needs these IAM rights.
- Kubernetes: the kind admin kubeconfig. `task agent:up` creates the Secret
  `agent-demo/bedrock-credentials`.

The agent's IAM user `agent-substrate-demo-bedrock` has no console access. Its inline policy
`bedrock-invoke-haiku-ca` grants only two things:

- `bedrock:InvokeModel` and `bedrock:InvokeModelWithResponseStream`, on the inference
  profile and on the `anthropic.claude-haiku-5-5` foundation model, in `ca-central-1` and
  `ca-west-1`.
- `bedrock:CallWithBearerToken` on `*`. Bedrock API keys require it.

IAM has no `bedrock:Converse` action. `bedrock:InvokeModel` authorizes the Converse API.
Bedrock rejects a key without `bedrock:CallWithBearerToken`, even when the invoke permission
is present.

## Procedures

Run every command from the repository root.

Check the prerequisites:

1. Install `task`, AWS CLI v2, Docker, kind and kubectl.
2. Write the demo account id and its SSO profile to
   `~/.config/agent-substrate-demo/aws.env`, mode `600`, outside the repository. Use two
   lines, `AWS_PROFILE=<SSO profile>` and `EXPECTED_ACCOUNT=<12-digit account id>`. The
   environment variables of the same names override the file, and `AWS_ENV_FILE` points to
   another file. The repository never contains these values.
3. Start an SSO session: `aws sso login --profile <SSO profile>`.

The demo uses these AWS settings:

| Item | Value |
| --- | --- |
| Account | `EXPECTED_ACCOUNT`, reached with the SSO profile `AWS_PROFILE` |
| Region | `ca-central-1` |
| Model | Claude Haiku 5.5, through the inference profile `ca.anthropic.claude-haiku-5-5` |
| Data location | The `ca.` profile routes to `ca-central-1` and `ca-west-1` only, so requests stay in Canada. The `us.` and `global.` profiles of the same model do not. |
| Identity | IAM user `agent-substrate-demo-bedrock`, tagged `project=agent-substrate-demo` |
| Credential | Bedrock API key, valid for 7 days |

Set up AWS:

1. Check the identity. The task fails if the account is not `EXPECTED_ACCOUNT`:
   `task aws:whoami`.
2. Create or update the IAM user and its policy. You can run it again safely: `task aws:up`.
3. Create a key: `task aws:key:rotate`. The task writes
   `~/.config/agent-substrate-demo/bedrock.env`, mode `600`, outside the repository. The file
   has three keys: `AWS_REGION`, `BEDROCK_MODEL_ID` and `AWS_BEARER_TOKEN_BEDROCK`.
4. Make one Converse call with the key alone: `task aws:test`.
5. Check the user, the policy and the key expiry: `task aws:status`. The task prints no
   secret.

In this account the first Converse call worked without a console step for model access. If
`task aws:test` returns `AccessDenied` for the model, the account has no access to the model,
or the policy does not cover it.

Enable the `llm` mode:

1. Deploy the agent on an existing platform cluster: `AGENT_MODE=llm task agent:up`.
   For the whole demo on kind, run `AGENT_MODE=llm task ate:up` instead.
2. `workspaces/agent/scripts/up.sh` turns the `.env` file into the Secret
   `agent-demo/bedrock-credentials`. The pod loads it with `envFrom`. Set `BEDROCK_ENV_FILE`
   to use another file.

The agent calls Bedrock with plain HTTPS and a bearer token, without an AWS SDK. No IAM access
key reaches the pod.

Rehearse the demo:

1. Run the scenario: `ALERT=synthetic WAIT_FOR_LEAK=true task ate:run`.
2. Read the reasoning that the task prints. In `llm` mode the decision step starts with
   `[llm ca.anthropic.claude-haiku-5-5, <input>+<output> tokens]`.
3. If the step starts with `[policy]` after `LLM unavailable (...)`, the agent fell back. See
   [Known issues and troubleshooting](#known-issues-and-troubleshooting).

`WAIT_FOR_LEAK=true` waits until Prometheus has two minutes of samples of the `orders` pod, so
the model sees a memory trend. Without it, the alert can arrive on a fresh pod with little
memory.

Rotate the key before it expires:

1. Check the expiry and the number of keys one week before the demo: `task aws:status`.
2. If the user has one key, create a new key: `task aws:key:rotate`. The previous key stays
   valid, so the running agent keeps working.
3. If the user has two keys, the task refuses, because IAM allows two keys per user. Run
   `REVOKE_OLD=true task aws:key:rotate` instead. The task creates the new key, then deletes
   all the other keys, including the one in the running Secret.
4. Reload the Secret immediately: `AGENT_MODE=llm task agent:up`. Until you do, a call made
   with a revoked key falls back to `policy`.

The current demo key expires on **2026-12-07 at 20:09, Montreal time** (2026-12-08 01:09
UTC). After that time every call falls back to `policy` with `HTTP 403`.

Switch back to the `policy` mode:

1. Run `AGENT_MODE=policy task agent:up`. The task deletes the Secret.

Remove the AWS resources after the demo:

1. Run `task aws:down`, and confirm the prompt. The task deletes the user, its keys, its
   policy and the local `.env` file. It acts only on a user tagged
   `project=agent-substrate-demo`.

## Known issues and troubleshooting

| Symptom in the reasoning or the logs | Cause | Action |
| --- | --- | --- |
| `LLM unavailable (HTTP 403). Falling back to the policy table.` | The key is invalid, expired or revoked, or the policy does not allow the model or `bedrock:CallWithBearerToken`. Bedrock answers 403 in each case. | Run `task aws:status` for the expiry and `task aws:test` from the workstation. Then run `task aws:key:rotate` and `AGENT_MODE=llm task agent:up` to reload the Secret. |
| `LLM unavailable (HTTP 400 ...)` | Bedrock rejected the request. The agent shows only the status code. Recent Claude models reject `temperature` (`` `temperature` is deprecated for this model``), so the agent does not send it. | Reproduce with the same body and read the response message. Do not add `temperature` to `inferenceConfig`. |
| `LLM unavailable (model chose a template outside the allow-list: '...')` | The model returned a template that is not one of the three. | No action. The policy table decided. The unit test `test_template_outside_allow_list_falls_back_to_policy` covers this case. |
| `LLM unavailable (timed out)` | No answer within `BEDROCK_TIMEOUT_SECONDS` (20 s). | Check the network from the pod. The policy table decided. |
| `LLM unavailable (Bedrock is not configured ...)` | The Secret is missing, or the pod did not restart after the Secret changed. | Run `AGENT_MODE=llm task agent:up`. |
| `task ate:run` ends with `nothing to approve, orders left running` | The model chose the read-only `collect-diagnostics`, which has no approval step. This is likely on a fresh pod. | This is normal. Use `WAIT_FOR_LEAK=true` for a reproducible run. |
| `AGENT_MODE=llm needs <file>` or `<file> has no <KEY>` | The local `.env` file is missing or incomplete. | Run `task aws:key:rotate`. |

## Backup and recovery

The only local state is `~/.config/agent-substrate-demo/bedrock.env`. Do not back it up.
To recover from a lost or damaged file, create a new key with `task aws:key:rotate`, then
reload the Secret with `AGENT_MODE=llm task agent:up`.

## Incident management

Identify the incident:

1. The reasoning shows `[policy]` after `LLM unavailable (...)` while `AGENT_MODE=llm`.
2. The remediation still runs with the `policy` table, so the demo is not blocked.

Resolve the incident:

1. Find the cause in [Known issues and troubleshooting](#known-issues-and-troubleshooting).
2. Run `task aws:test`, then rehearse again with `task ate:run`.

Handle a leaked key as a security incident:

1. Revoke the key immediately with `aws iam delete-service-specific-credential`, or remove
   everything with `task aws:down`.
2. Create a new key with `task aws:key:rotate`, and reload the Secret.

Do not commit the `.env` file. Do not paste the key in an issue, a log or a command line. The
Prek hooks `detect-private-key` and `gitleaks` run on every commit, but they only catch some
mistakes.

### Escalation procedures

- If `task aws:test` fails with an `AccessDenied` that the policy does not explain, escalate
  to the administrator of the demo AWS account.
- If Bedrock fails during the demo, continue in `policy` mode. The fallback is automatic.

## Supporting documentation

### Decision flow in `llm` mode

The agent sends the alert and the facts it read in one Converse call: the catalog owner,
`dependsOn`, the runbook link, and the memory trend from Prometheus. The call forces the tool
`decide_remediation` with `toolChoice`, so the answer is a structured decision with
`diagnosis`, `strategy` and `template`. The agent then checks the answer:

- `template` must be one of the three pre-approved WorkflowTemplates, or `none`.
- `diagnosis` and `strategy` must be non-empty text.
- The model must call the tool exactly once.

A failure is an HTTP error, a timeout (20 s, `BEDROCK_TIMEOUT_SECONDS`), an answer without the
tool call, or a template outside the list. The reasoning names the failure, for example
`LLM unavailable (HTTP 403). Falling back to the policy table.`

The model has no access to the cluster. The agent enforces these limits in code:

- The agent never runs `kubectl`. It only submits a WorkflowTemplate.
- The approval level is fixed per template in `TEMPLATES` in `workspaces/agent/app/agent.py`.
  A restart always stops at the `human-approval` step.
- Targets stay in `ALLOWED_TARGET_NAMESPACES`, which is `shop`.

The agent writes the decision to ConfigMap `incident-<id>-reasoning`, the same one as in
`policy` mode, so the Backstage card does not change. Each decision step names its source:
`[policy]` or `[llm <model>, <input>+<output> tokens]`. The remediation flow is the
[self-healing flow](../architecture/self-healing-flow.md) view.

### Cost and security

- One decision uses about 1,300 input tokens and 300 output tokens, and Bedrock answers in
  about 2 seconds. These values come from the reasoning of the kind rehearsals, not from a
  load test.
- The agent makes one call per new alert. A repeated alert with the same fingerprint and start
  time creates no second workflow and no second call.
- The key is limited to one model and expires after 7 days.
- Alert and catalog text reaches the model as data. The system prompt says so. The agent, not
  the prompt, enforces the allow-list, the approval level and the namespace check.
- A possible hardening, not implemented: send the agent's Bedrock traffic through an egress
  gateway of Agent Substrate, so that only that host is reachable.

### What was verified

| Statement | Checked by |
| --- | --- |
| Converse works with the key alone on `ca.anthropic.claude-haiku-5-5` in `ca-central-1` | `task aws:test`, real call |
| A model outside the policy is refused (`HTTP 403`), and an invalid key gives `HTTP 403` | Real calls with `curl` |
| This model rejects `temperature` (`HTTP 400`, `` `temperature` is deprecated for this model``) | Real call with `curl` |
| Fallback on timeout, HTTP error, answer outside the list, and no tool call. The token never reaches the reasoning. | Unit tests of the agent (`task agent:unit`, fake Bedrock client) |
| Rehearsal on kind in `llm` mode | Reported in `.task/ate/README.md`: 4 runs, `diagnose-and-restart` each time. Read, not repeated for this page. |
| Token volume and 2 s latency | Read from the reasoning of those rehearsals |
| Expired key behavior (`HTTP 403`) | Deduced from the invalid-key response, not tested with a real expired key |
