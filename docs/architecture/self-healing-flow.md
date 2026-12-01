# Self-healing flow

```likec4-view project=agent-substrate-demo
self-healing-flow
```

## The decision step

After reading the catalog, the agent decides in one of two ways:

- `AGENT_MODE=llm`: a Converse call to Amazon Bedrock (`ca-central-1`) with the
  alert facts, the memory trend and the catalog entity, and a forced tool call
  `decide_remediation`. The answer is checked against the allow-list of
  WorkflowTemplates.
- `policy` (default), or the LLM call failed: the fixed **policy table** decides
  (`ServiceMemoryLeak` gives `diagnose-and-restart`: evidence first, then approval, then restart). Any error, a timeout (20 s) or an
  answer outside the allow-list triggers this fallback, and the reasoning shows
  `LLM unavailable (...)`.

Both paths end the same way: the agent writes its reasoning, submits a
pre-approved workflow, and a human approves it on the Backstage card.
