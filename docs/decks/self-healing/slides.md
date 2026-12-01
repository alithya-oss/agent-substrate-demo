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

<div class="grid grid-cols-[3fr_2fr] gap-6 items-center -mt-4">

<C4View id="self-healing-flow" height="480px" />

<div class="text-sm">

1. `ServiceMemoryLeak` se déclenche sur `orders`.
2. L'agent lit propriétaire, dépendances et runbook dans le catalogue.
3. Il soumet un workflow pré-approuvé.
4. La carte Backstage montre son raisonnement.
5. L'action critique attend une approbation.
6. Un humain approuve ou annule dans la carte.
7. La carte libère ou arrête l'étape.
8. Argo Workflows agit sur Kubernetes.
9. `orders` est remédié.

</div>

</div>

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

# Sur kind : la carte attend un humain

<div class="flex gap-6 items-start">

<img src="/demo/kind-card-pending.png" alt="Carte Self-healing sur kind, en attente d'approbation" class="w-150 rounded shadow" />

<div class="text-sm">

- Alerte **réelle** `ServiceMemoryLeak` sur `orders`.
- Raisonnement de l'agent, avec `Catalog (backstage)` : il a lu le vrai catalogue.
- `rolling-restart` suspendu sur `human-approval`.

</div>

</div>

<div class="mt-3 text-xs opacity-70">

Capture prise sur le cluster kind de la répétition (`demo/`, 30/11).

</div>

---

# Sur kind : Approve, puis Cancel

<div class="grid grid-cols-2 gap-4 items-start">

<div>

<img src="/demo/kind-card-approved.png" alt="Carte Self-healing sur kind après Approve" class="rounded shadow" />

<div class="text-xs mt-2">

**Approve** : `human-approval` repris par `system:serviceaccount:remediation:backstage`, puis `restart` et `verify` en `Succeeded`. Audit `remediation-decision`.

</div>

</div>

<div>

<img src="/demo/kind-card-cancelled.png" alt="Carte Self-healing sur kind après Cancel" class="rounded shadow" />

<div class="text-xs mt-2">

**Cancel** (alerte synthétique) : workflow arrêté (`Failed`), `orders` intact.

</div>

</div>

</div>

---

# Démo en direct

Répétée de bout en bout sur kind le 30/11 (`demo/`, `task up` puis `task run`).

| Étape | Temps depuis le lancement de `task run` |
| --- | --- |
| `ServiceMemoryLeak` passe en `firing` | **191 s** |
| Workflow soumis et suspendu sur `human-approval` | **192 s** (1 s après l'alerte) |
| Clic sur **Approve** dans la carte, pod `orders` remplacé | **246 s** |

<div class="mt-4 text-sm">

L'heure de l'alerte varie avec l'âge du pod `orders` au lancement de `task run` (149 s lors d'une autre exécution) :
la fuite est de 512 KiB/s et l'alerte se déclenche à 60 % de 128Mi pendant 1 min.

</div>

<!--
~4 à 5 min. Lancer task run environ 3 min avant cette slide, ou ALERT=synthetic task run pour une alerte immédiate.
Plan B si la démo échoue : revenir aux deux slides « Sur kind » (captures de la répétition).
-->

---

# Ce qui est réel, ce qui est simulé

| Partie | Statut |
| --- | --- |
| Règle Prometheus, route Alertmanager, webhook | Réel |
| Soumission du workflow, suspension sur `human-approval` | Réel |
| Approve / Cancel depuis la carte Backstage, audit | Réel |
| Lecture du catalogue Backstage | Réel (jeton statique restreint à `catalog.entity.read`) |
| Raisonnement dans une ConfigMap | Réel |
| Diagnostic et stratégie | **Simulés** (table de politique fixe, pas de LLM) |
| Agent comme acteur de l'Agent Substrate | **Pas encore fait** (Deployment ordinaire) |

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
