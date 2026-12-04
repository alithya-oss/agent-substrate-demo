# agent-substrate-demo

Local kind demo: self-healing infrastructure with Agent Substrate, Argo Workflows, Backstage and kube-prometheus.

## Layout

| Path | Content |
| --- | --- |
| `workspaces/<workspace>/containers/<image>/` | One directory per container image, owned by its workspace: `Dockerfile`, `Dockerfile.dockerignore`, README (purpose, environment variables, commands). Built from the repository root. `containers/` at the root keeps the index [`containers/README.md`](containers/README.md) and the `techdocs-build` image. |
| `workspaces/<workspace>/deploy/kubernetes/` | Kubernetes manifests (kustomizations, Helm values, templates) owned by the workspace. |
| `workspaces/` | Workspaces that can be tested on their own: `platform` (kind, Agent Substrate, kube-prometheus-stack, Argo Workflows, Backstage install), `services` (the 3 microservices), `agent` (alert receiver and remediation agent), `actor-lifecycle` and `actor-kube-apiserver-proxy` (TypeScript on Bun, the relay and the Kubernetes API proxy of the agent actor mode), `backstage` (Backstage app and plugins). Each has its Taskfile and README. |
| `.task/ate/` | Commands of the whole Agent Substrate demo (`task ate:*`): build everything on one kind cluster, play the scenario, tear down. |
| `.task/aws/` | AWS resources of the LLM mode (`task aws:*`). |
| `docs/architecture/c4/` | LikeC4 model, rendered in TechDocs (`docs/architecture/*.md`). |
| `docs/guides/` | Guides, for example [configure the agent LLM with Amazon Bedrock](docs/guides/bedrock-llm.md). |
| `docs/decks/` | Slidev decks. |

## Tasks

[Task](https://taskfile.dev) is the entry point. The root `Taskfile.yml` includes every workspace under its own namespace (`platform:`, `services:`, `agent:`, `backstage:`), the demo under `ate:` and the AWS lifecycle under `aws:`. `task --list` shows them all.

```bash
task ate:up      # whole stack on kind (add AGENT_MODE=llm for Bedrock)
task ate:run     # real alert, agent, suspended workflow, Approve on the Backstage card
task ate:down
```

### AWS resources (Bedrock)

The LLM mode of the agent calls Amazon Bedrock. `task aws:*` manages what it needs in the demo account (region `ca-central-1`): an IAM user `agent-substrate-demo-bedrock` tagged `project=agent-substrate-demo`, an inline policy limited to the `ca.anthropic.claude-haiku-5-5` inference profile, and a time-limited Bedrock API key.

Prerequisites: `task`, AWS CLI v2, and an SSO session on the demo account. Put `AWS_PROFILE=<SSO profile>` and `EXPECTED_ACCOUNT=<12-digit account id>` in `~/.config/agent-substrate-demo/aws.env` (mode 600, outside the repository), or export them. The repository never contains them. Override with `AWS_PROFILE`, `AWS_REGION`, `BEDROCK_MODEL_ID`, `KEY_DAYS` and the other variables listed in `.task/aws/Taskfile.yml`.

Order of use:

1. `task aws:whoami` shows the identity and fails if the account is not `EXPECTED_ACCOUNT`. Every admin task runs this check.
2. `task aws:up` creates or updates the user and the policy. It can be re-run.
3. `task aws:key:rotate` issues a 7-day key into `~/.config/agent-substrate-demo/bedrock.env` (mode 600, outside the repository). The previous key stays valid. IAM allows two keys per user: add `REVOKE_OLD=true` to delete the others.
4. `task aws:test` makes one Converse call with the key alone.
5. `AGENT_MODE=llm task agent:up` reloads the cluster Secret from that file.
6. `task aws:status` lists the user, policy, keys and expiry without printing any secret.
7. `task aws:down` deletes the user, its keys, its policy and the local key file, after a confirmation prompt. It only deletes a user tagged `project=agent-substrate-demo`.

Before the demo: the current key expires on **2026-12-07 20:09 (Montreal time)**, 2026-12-08 01:09 UTC. Run `task aws:status` the week before, then `task aws:key:rotate` and reload the Secret if the expiry is close. Run `task aws:down` after the demo.

Scripts live in `.task/aws/scripts` and are covered by the ShellCheck and yamllint hooks (`task lint`, or `prek run --all-files`).
