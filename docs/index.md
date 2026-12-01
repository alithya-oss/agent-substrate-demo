# Self-healing platform demo

Local kind platform where an agent (Agent Substrate) diagnoses Prometheus alerts, reads the Backstage catalog and submits a pre-approved Argo Workflow, with human approval for critical actions.

See [Architecture](architecture/index.md). The source model is in `docs/architecture/c4` (LikeC4).

To enable the `llm` decision mode of the agent, see [Configure the agent LLM with Amazon Bedrock](guides/bedrock-llm.md).
