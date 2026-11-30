---
theme: default
title: Remédiation autonome d'incidents
info: |
  Démo locale sur kind : Agent Substrate, Argo Workflows, Backstage et
  kube-prometheus. Durée visée : 10 à 15 minutes.
addons:
  - slidev-addon-likec4-demo
transition: slide-left
mdc: true
---

# Remédiation autonome d'incidents

Self-healing infrastructure, en local sur kind

Agent Substrate · Argo Workflows · Backstage · kube-prometheus

<!-- markdownlint-disable-file MD025 -->

<!--
~30 s. Annoncer le fil : une alerte réelle, un agent qui raisonne, un workflow pré-approuvé, un humain qui décide.
-->

---

# Le problème

- Une alerte se déclenche à 3 h du matin sur un microservice.
- Il faut retrouver le propriétaire, les dépendances, les logs et le runbook.
- La correction est souvent connue d'avance, et pourtant appliquée à la main.

Peut-on laisser un agent faire ce travail **sans** lui confier `kubectl` ?

<!--
~1 min.
-->

---

# L'idée : raisonnement et déterminisme séparés

| Rôle | Qui |
| --- | --- |
| Détecter | Prometheus et Alertmanager |
| Raisonner, choisir une stratégie | L'agent (Agent Substrate) |
| Connaître le service | Le catalogue Backstage |
| Agir | Un Argo Workflow **pré-approuvé** |
| Décider si l'action est critique | Un humain, dans Backstage |

L'agent ne lance aucune commande sur le cluster : il soumet un workflow d'une liste autorisée.

<!--
~1 min 30. C'est le message clé de la présentation.
-->

---

# Contexte

<C4View id="context" height="400px" />

---

# Conteneurs

<C4View id="containers" height="420px" />

<!--
Un seul cluster kind. Workspaces indépendants : platform, services, agent, backstage.
-->

---

# Le flux de remédiation

<C4View id="self-healing-flow" height="420px" />

<!--
~1 min. Suivre la flèche : alerte, agent, catalogue, workflow, approbation, remédiation.
-->

---

# Le service défectueux

<C4View id="workloads" height="300px" />

- `orders` fuit **512 KiB/s** (`LEAK_BYTES_PER_SEC`).
- Limite mémoire : **128Mi**, atteinte en environ **3 minutes**.
- Alerte `ServiceMemoryLeak`. Runbook : `services/runbooks/memory-leak.md`.

---

# Ce que fait l'agent

1. Reçoit l'alerte d'Alertmanager (`POST /alert`, namespace `agent-demo`).
2. Lit `component:default/orders` dans le catalogue : propriétaire, `dependsOn`, runbook.
3. Écrit son raisonnement, étape par étape : ConfigMap `incident-<id>-reasoning`.
4. Soumet `rolling-restart` avec `approval=required`, label `app=orders`.

Le workflow s'arrête sur l'étape `human-approval`.

<div class="mt-6 p-3 border-l-4 border-amber-500 bg-amber-500/10">

**Raisonnement simulé.** Dans cette démo, le diagnostic vient d'une table de politique fixe
(`ServiceMemoryLeak` → `rolling-restart`), sans modèle de langage. L'agent tourne comme un
Deployment, pas encore comme acteur de l'Agent Substrate.

</div>

---

# Argo Workflows : l'action pré-approuvée

<C4View id="argo-components" height="300px" />

- `rolling-restart` : `human-approval` (suspend), puis `restart`, puis `verify`.
- Le ServiceAccount de Backstage peut `resume` et `stop`, pas soumettre ni supprimer.

---

# Backstage : l'humain dans la boucle

<C4View id="backstage-components" height="300px" />

Carte **Self-healing** sur la page de `orders` : raisonnement de l'agent, DAG du workflow,
boutons **Approve / Cancel**. Permission `agent-remediation.approve`, chaque décision est auditée.

---

# La carte : en attente d'un humain

<div class="flex gap-6 items-start">

<img src="/demo/card-pending.png" alt="Carte Self-healing en attente d'approbation" class="h-100 rounded shadow" />

<div class="text-sm">

- Raisonnement de l'agent, étape par étape.
- DAG du workflow `rolling-restart` : `human-approval` **attend**.
- **Approve** reprend l'étape, **Cancel** arrête le workflow.

</div>

</div>

<div class="mt-3 text-xs opacity-70">

Capture du test d'écran de `backstage/e2e` (faux serveur Argo), pas encore du cluster kind.

</div>

---

# La carte : après Approve

<div class="flex gap-6 items-start">

<img src="/demo/card-approved.png" alt="Carte Self-healing après approbation" class="h-100 rounded shadow" />

<div class="text-sm">

- `human-approval`, `restart`, puis `verify` passent à `Succeeded`.
- Un seul appel `resume`, avec le jeton du ServiceAccount `backstage`.
- La décision est tracée dans l'audit de Backstage.

</div>

</div>

<div class="mt-3 text-xs opacity-70">

Capture du test d'écran de `backstage/e2e` (faux serveur Argo), pas encore du cluster kind.

</div>

---

```yaml
layout: center
```

# Démo en direct

<div class="mt-4 p-4 border-2 border-dashed border-gray-400 rounded">

**À compléter après la répétition sur kind.**

1. `task up` dans `platform/` et `services/` : `orders` commence à fuir.
2. `ServiceMemoryLeak` passe en `firing` dans Alertmanager.
3. La carte Self-healing de `orders` affiche le raisonnement et le DAG suspendu.
4. Clic sur **Approve** : `restart`, puis `verify`, passent au vert.

</div>

<!--
~4 à 5 min. Placeholder : temps et captures à fixer après la répétition sur kind.
Plan B si la démo échoue : revenir aux deux slides de la carte (captures du test d'écran).
-->

---

# Ce qui est réel, ce qui est simulé

| Partie | Statut |
| --- | --- |
| Règle Prometheus, route Alertmanager, webhook | Réel |
| Soumission du workflow, suspension sur `human-approval` | Réel |
| Lecture du catalogue Backstage | Réel avec `CATALOG_URL`, sinon fichier local |
| Raisonnement dans une ConfigMap | Réel |
| Diagnostic et stratégie | **Simulés** (table fixe, pas de LLM) |
| Agent comme acteur de l'Agent Substrate | **Pas encore fait** |

---

# À retenir

- L'agent propose, un workflow pré-approuvé exécute, un humain décide.
- Le catalogue Backstage donne à l'agent le contexte du service.
- Les droits sont étroits : l'agent ne touche pas `shop`, Backstage ne peut que reprendre ou arrêter.
- Tout est en code : workflows, RBAC, diagrammes LikeC4, ce deck.

Dépôt : `github.com/alithya-oss/agent-substrate-demo`

---

```yaml
layout: center
```

# Questions ?
