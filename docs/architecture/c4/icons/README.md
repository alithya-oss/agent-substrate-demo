# Icons of the LikeC4 model

## CNCF project logos

| File | Project | Source in `cncf/artwork` |
| --- | --- | --- |
| `argo-icon-color.svg` | Argo | `projects/argo/icon/color/argo-icon-color.svg` |
| `backstage-icon-color.svg` | Backstage | `projects/backstage/icon/color/backstage-icon-color.svg` |
| `kubernetes-icon-color.svg` | Kubernetes | `projects/kubernetes/icon/color/kubernetes-icon-color.svg` |
| `prometheus-icon-color.svg` | Prometheus | `projects/prometheus/icon/color/prometheus-icon-color.svg` |

Copied unmodified from <https://github.com/cncf/artwork> at commit
`9f45c2937e24a9f74cd8c609a45d492844fc5f10` (2026-11-27).

The `cncf/artwork` repository makes its artwork available under the
[Linux Foundation trademark usage guidelines](https://www.linuxfoundation.org/trademark-usage/)
(see its `LICENSE.md`). These logos are trademarks of The Linux Foundation and
its projects. Here they only identify which project each element of the
diagrams is. They do not mean that The Linux Foundation, the CNCF or these
projects sponsor or endorse this demo. Keep the files unmodified (no recolor,
crop or distortion).

The model references them by relative path (`./icons/...`). LikeC4 inlines them
as `data:` URIs when it builds the diagrams, so TechDocs and the Slidev deck
need no network access to show them.

## AWS logo

| File | Service | Source |
| --- | --- | --- |
| `amazon-bedrock-64.svg` | Amazon Bedrock | `Architecture-Service-Icons_07312026/Arch_Artificial-Intelligence/64/Arch_Amazon-Bedrock_64.svg` of the AWS Architecture Icons asset package (July 2026 release), <https://aws.amazon.com/architecture/icons/> |

Copied unmodified. The icon identifies the AWS service in the diagrams. AWS
and Amazon Bedrock are trademarks of Amazon.com, Inc. or its affiliates, and
this use does not mean that AWS sponsors or endorses the demo. Follow the usage
terms on the AWS icons page.

## Elements without a CNCF logo

Agent Substrate, the remediation agent, the policy table, the demo platform and the demo
microservices have no logo in `cncf/artwork`. They use generic icons of the
[Bootstrap Icons](https://icons.getbootstrap.com/) set (MIT license) that ships
with LikeC4:

| Element | Icon |
| --- | --- |
| Self-healing platform (`demo`) | `bootstrap:diagram-3` |
| Agent Substrate (`demo.substrate`) | `bootstrap:cpu` |
| Remediation agent (`demo.substrate.agent`) | `bootstrap:robot` |
| Demo microservices (`demo.workloads`) | `bootstrap:box-seam` |
| `catalog`, `payments`, `orders` (kind `microservice`) | `bootstrap:box-seam` |

kind, Alertmanager and Grafana have no separate element in the model, so they
have no icon.
