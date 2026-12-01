# @alithya-oss/plugin-agent-remediation

Entity card (new frontend system) that shows what the remediation agent did
for a component: its reasoning, the Argo Workflow it submitted as a DAG, and
**Approve / Cancel** while the workflow waits on its `human-approval` step.

The card shows on entities with the `argoworkflows.argoproj.io/workflow-selector`
annotation. It needs `@alithya-oss/plugin-agent-remediation-backend`.

See the [workspace README](../../README.md) for the data flow and the checks.
