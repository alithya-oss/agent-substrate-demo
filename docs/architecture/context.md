# Context

```likec4-view project=agent-substrate-demo
context
```

The only system outside the platform that the agent calls is **Amazon Bedrock**,
the LLM of the `llm` decision mode (`AGENT_MODE=llm`). The call leaves the kind
cluster for AWS, region `ca-central-1`. With the default `policy` mode, nothing
leaves the cluster. See [Amazon Bedrock boundary](containers.md#amazon-bedrock-boundary).
