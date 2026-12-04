# Containers

```likec4-view project=agent-substrate-demo
containers
```

## Amazon Bedrock boundary

The remediation agent is the only container that talks to Amazon Bedrock, and
only when `AGENT_MODE=llm`. The default mode is `policy`.

| Aspect | Value |
| --- | --- |
| Call | Converse API over plain HTTPS (no AWS SDK), with a forced tool call `decide_remediation` |
| Region and model | `ca-central-1`, inference profile `ca.anthropic.claude-haiku-5-5` (the `ca.` profile keeps requests in Canada) |
| Credential | A Bedrock API key (bearer token, 7 days) in Secret `agent-demo/bedrock-credentials`, loaded with `envFrom`. No IAM access key reaches the pod. |
| What the model can choose | `rolling-restart`, `collect-diagnostics`, `diagnose-and-restart`, `scale-out` (1 to 3 replicas), `rollout-undo`, or `none` (escalate). It may add a `target`: the alerting service or one of its `dependsOn` in `shop`, else the policy table decides. The approval level of each template is fixed by the agent. |
| Fallback | Any error, a timeout (20 s) or an answer outside the allow-list makes the **policy table** decide. The reasoning says so. |

The model only returns a choice. It runs nothing: Argo Workflows executes the
pre-approved template, and a human approves the critical steps. Full guide:
[Configure the agent LLM with Amazon Bedrock](../guides/bedrock-llm.md).

## Agent Substrate and the agent

Agent Substrate (`ate-system`) and the remediation agent are two separate
containers. By default the agent is a plain Deployment (`alert-receiver` in
`agent-demo`) with no link to the substrate. With `AGENT_RUNTIME=actor` it runs
as an actor on the substrate, woken through a relay and `atenet-router`. See
[Agent Substrate in kind](substrate-in-kind.md).
