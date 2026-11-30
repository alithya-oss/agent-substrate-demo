# @alithya-oss/plugin-agent-remediation-backend

Backend of the agent remediation card.

| Route | |
|---|---|
| `GET /api/agent-remediation/incidents?entityRef=<ref>` | Incidents of the entity: reasoning, DAG, approval state |
| `POST /api/agent-remediation/incidents/<id>/approval` | `{"entityRef", "decision": "approve" \| "cancel"}`: resume or stop the workflow |

Permission: `agent-remediation.approve`. Configuration: `agentRemediation`
(see `config.d.ts`). Without it, the routes answer 503.

See the [workspace README](../../README.md) for the data flow and the checks.
