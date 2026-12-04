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
| Raisonner, choisir une stratégie | L'agent, avec Amazon Bedrock en mode `llm` |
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

<div class="text-sm mt-2">

Seul système externe appelé par l'agent : **Amazon Bedrock** (mode `llm`, région `ca-central-1`).

</div>

---

# Conteneurs

<C4View id="containers" height="350px" />

<div class="text-sm mt-2">

L'agent est le seul conteneur qui appelle Amazon Bedrock : appel Converse en HTTPS, outil forcé `decide_remediation`, clé dans le Secret `agent-demo/bedrock-credentials`.

</div>

<!--
Un seul cluster kind. Workspaces indépendants : platform, services, agent, backstage.
-->

---

# Agent Substrate : ce que c'est

<div class="text-sm">

| Fonctionnalité | En une phrase |
| --- | --- |
| Acteurs et workers | Un grand nombre d'acteurs (agents) sont répartis sur un petit pool de pods workers déjà démarrés. |
| Suspend / resume | Un acteur inactif est suspendu, sa mémoire et son système de fichiers sont sauvegardés en snapshot. Une requête le reprend. |
| Sandboxes | Chaque acteur tourne dans gVisor ou une microVM, jamais dans un conteneur Linux simple. |
| Identité | Un certificat SPIFFE de courte durée par acteur actif. |
| Zéro identifiant dans le sandbox | La passerelle de sortie `atenet-egress` injecte les identifiants hors du sandbox. |
| Réseau | Refus par défaut. Entrée uniquement par le routeur `atenet-router`. |

</div>

<div class="mt-3 text-xs opacity-70">

Source : documentation officielle du substrate (`README.md`, `docs/concepts/architecture.md`). Ce que la démo en utilise : les deux slides suivantes.

</div>

<!--
~1 min. Présenter ce que le substrate apporte, d'après sa documentation. Ne pas laisser croire que la démo exécute l'agent dessus.
-->

---

# Agent Substrate dans kind

<div class="grid grid-cols-[5fr_6fr] gap-5 items-center">

<C4View id="substrate-in-kind" height="400px" />

<div class="text-sm">

`install-substrate.sh` suit le quickstart, version `v1.0.1` par défaut :

1. Cluster kind et registre local (`hack/create-kind-cluster.sh`), sauf si le cluster existe.
2. Plan de contrôle, PostgreSQL et stockage de snapshots dans `ate-system` (`ate-setup deploy ate-system`).
3. Classes de sandbox : `gvisor` et `microvm` par défaut. Sur cet hôte, `gvisor` seul : Docker utilise `userns-remap`, ce qui fait échouer le téléversement des ressources microVM.
4. Fournisseur d'identifiants `k8s.io` et ingress limité à une identité SPIFFE.
5. Test de fumée : exemple `counter` et plugin `kubectl-ate`.

Par défaut, l'agent est un <K8sIcon name="deploy" />Deployment ordinaire, sans lien avec <K8sIcon name="ns" />`ate-system`. Avec `AGENT_RUNTIME=actor` (optionnel), il devient un acteur `gvisor` : Alertmanager passe par un relais et `atenet-router`, et les appels sortants par `atenet-egress`.

</div>

</div>

<!--
~1 min. Être clair : le Deployment reste le mode par défaut. Le mode acteur est optionnel et vérifié sur cette machine, en `gvisor` seulement.
-->

---

# Ce que la démo utilise du substrate

<div class="text-sm">

| Fonctionnalité | Dans la démo |
| --- | --- |
| Cluster kind et registre local | **Exercé** (`install-substrate.sh`) |
| Plan de contrôle, PostgreSQL, stockage de snapshots | **Exercé** : déployés, Deployments `Available` (`task platform:test`) |
| Classes de sandbox `gvisor`, `microvm` | `gvisor` **installée** ; `microvm` non installée ici (Docker `userns-remap`) |
| Fournisseur d'identifiants `k8s.io` | **Installé**, refus par défaut. Mode acteur : une autorisation par atespace, le jeton Backstage est injecté par la passerelle |
| Ingress limité à une identité SPIFFE | **Configuré** ; mode acteur : l'identité du relais est ajoutée à la liste |
| Exemple `counter`, plugin `kubectl-ate` | **Déployé / installé** ; le mode acteur crée l'acteur `alert-receiver` |
| Suspend / resume, snapshots, routage, passerelle de sortie | **Exercé en mode acteur** (réveil par une alerte réelle en 2 s). Remise en sommeil : **exercée**, par le relais (`SuspendActor`) 10 min après la dernière alerte, le substrate n'en a pas |

</div>

<!--
~1 min. Sources : workspaces/platform/scripts/install-substrate.sh, docs/architecture/substrate-in-kind.md, .task/ate/README.md. Le mode acteur est optionnel (`AGENT_RUNTIME=actor`) ; par défaut, rien de cette table n'est exercé par l'agent.
-->

---

# Le flux de remédiation

<div class="grid grid-cols-[3fr_2fr] gap-6 items-center -mt-4">

<C4View id="self-healing-flow" height="480px" />

<div class="text-sm">

1. `ServiceMemoryLeak` se déclenche sur `orders`.
2. L'agent lit propriétaire, dépendances et runbook dans le catalogue.
3. Il décide : Amazon Bedrock en mode `llm`, table de politique en mode `policy` ou en repli. Puis il soumet un workflow pré-approuvé.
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

<div class="mt-2">

<K8sIcon name="ns" />`shop` · <K8sIcon name="deploy" />Deployment `orders` · <K8sIcon name="pod" />pod, limite 128Mi

</div>

- `orders` fuit **512 KiB/s** (`LEAK_BYTES_PER_SEC`).
- Limite mémoire : **128Mi**, atteinte en environ **3 minutes**.
- Alerte `ServiceMemoryLeak`. Runbook : `workspaces/services/runbooks/memory-leak.md`.

---

# Ce que fait l'agent

1. Reçoit l'alerte d'Alertmanager (`POST /alert`, namespace `agent-demo`).
2. Lit `component:default/orders` dans le catalogue : propriétaire, `dependsOn`, runbook.
3. Écrit son raisonnement, étape par étape : <K8sIcon name="cm" />ConfigMap `incident-<id>-reasoning`.
4. Soumet un workflow pré-approuvé avec `approval=required`, label `app=orders`.

Le workflow s'arrête sur l'étape `human-approval`.

<div class="mt-6 p-3 border-l-4 border-amber-500 bg-amber-500/10">

**Deux modes de décision** (`AGENT_MODE`) : `policy` par défaut, table fixe et déterministe,
ou `llm`, un modèle Amazon Bedrock. Par défaut l'agent est un Deployment ; en option
(`AGENT_RUNTIME=actor`), un acteur de l'Agent Substrate.

</div>

---

# Argo Workflows : l'action pré-approuvée

<C4View id="argo-components" height="300px" />

- `rolling-restart` : `human-approval` (suspend), puis `restart`, puis `verify`.
- `diagnose-and-restart` (mode `llm`) : `pods`, `logs`, `events`, puis `human-approval`, `restart`, `verify`.
- Le <K8sIcon name="sa" />ServiceAccount de Backstage peut `resume` et `stop`, pas soumettre ni supprimer.

---

# Backstage : l'humain dans la boucle

<C4View id="backstage-components" height="300px" />

Carte **Self-healing** sur la page de `orders` : raisonnement de l'agent, DAG du workflow,
boutons **Approve / Cancel**. Permission `agent-remediation.approve`, chaque décision est auditée.

---

# Démo en direct

Répétée de bout en bout sur kind le 30/11 (`task ate:up` puis `task ate:run`), en mode `policy`, le mode prévu pour la scène.

| Étape | Temps depuis le lancement de `task ate:run` |
| --- | --- |
| `ServiceMemoryLeak` passe en `firing` | **191 s** |
| Workflow soumis et suspendu sur `human-approval` | **192 s** (1 s après l'alerte) |
| Clic sur **Approve** dans la carte, pod `orders` remplacé | **246 s** |

<div class="mt-4 text-sm">

L'heure de l'alerte varie avec l'âge du pod `orders` au lancement de `task ate:run` (149 s lors d'une autre exécution) :
la fuite est de 512 KiB/s et l'alerte se déclenche à 60 % de 128Mi pendant 1 min.

</div>

<!--
~4 à 5 min. Lancer task ate:run environ 3 min avant cette slide, ou ALERT=synthetic task ate:run pour une alerte immédiate.
Plan B si la démo échoue : aller aux slides d'annexe « Sur kind » (captures de la répétition).
-->

---

# Ce qui est réel, ce qui est simulé

<div class="text-xs status-table">

| Partie | Statut |
| --- | --- |
| Règle Prometheus, route Alertmanager, webhook | <span class="dot dot-green"></span>Réel |
| Soumission du workflow, suspension sur `human-approval` | <span class="dot dot-green"></span>Réel |
| Approve / Cancel depuis la carte Backstage, audit | <span class="dot dot-green"></span>Réel |
| Lecture du catalogue Backstage | <span class="dot dot-green"></span>Réel (jeton statique restreint à `catalog.entity.read`) |
| Raisonnement dans une ConfigMap | <span class="dot dot-green"></span>Réel |
| Diagnostic et stratégie, mode `policy` (défaut) | <span class="dot dot-orange"></span>Simulé (table de politique fixe) |
| Diagnostic et stratégie, mode `llm` | <span class="dot dot-green"></span>Réel (Bedrock), validé contre la liste autorisée, **non déterministe** |
| Agent comme acteur de l'Agent Substrate (optionnel, `gvisor`) | <span class="dot dot-green"></span>Réel en mode `policy`. Mode `llm` : appel Bedrock vérifié, parcours d'approbation complet **non vérifié** |
| Remise en sommeil de l'acteur après 10 min sans alerte | <span class="dot dot-green"></span>Réel (par le relais, rôle `editor` sur l'atespace) |
| Trois scénarios d'injection de panne (charge, dépendance, déploiement défectueux) | <span class="dot dot-green"></span>Réel sur kind en mode `policy` (acteur) : alerte réelle, workflow naïf soumis, en attente sur `human-approval`, annulé. Mode `llm` **non vérifié** |
| Choix `scale-out`, `rollout-undo`, cible `payments` par le mode `llm` | <span class="dot dot-orange"></span>Validation en code testée avec un modèle simulé. Gabarits `scale-out` et `rollout-undo` installés sur kind, jamais exécutés. Réponses réelles de Bedrock **non vérifiées** |
| Classe `microvm`, relais à plusieurs réplicas | <span class="dot dot-grey"></span>Pas encore fait |

</div>

<div class="text-xs mt-2 opacity-80">

**Deployment ou acteur ?** Le Deployment reste le mode par défaut ; l'acteur est optionnel (`AGENT_RUNTIME=actor`). Alertmanager ne peut pas appeler un acteur : `atenet-router` exige un certificat mTLS et l'en-tête `ate-target-actor`. Un relais (`actor-lifecycle`) fournit les deux. L'acteur n'a pas de jeton Kubernetes : un proxy étroit (`actor-kube-apiserver-proxy`) lui donne accès aux ConfigMaps et Workflows de `remediation`. Le jeton Backstage et la clé Bedrock sont injectés par la passerelle de sortie. Le relais remet l'acteur en sommeil 10 min après la dernière alerte. Reste à faire : `microvm`, relais multi-réplicas.
</div>

<style>
.status-table td, .status-table th { padding-top: 0.2rem; padding-bottom: 0.2rem; }
.dot { display: inline-block; width: 0.7em; height: 0.7em; border-radius: 50%; margin-right: 0.4em; vertical-align: -0.05em; }
.dot-green { background: #22a06b; }
.dot-orange { background: #f5a623; }
.dot-grey { background: #c8c8c8; }
</style>

---

# Challenger l'architecture : les composants `actor-*`

<div class="text-sm">

Le mode acteur ajoute deux composants maison (TypeScript sur Bun). Un projet CNCF pourrait-il les remplacer ?

| Composant | Ce qu'il fait | Candidat CNCF | Pourquoi il ne suffit pas |
| --- | --- | --- | --- |
| `actor-lifecycle` | Reçoit l'alerte, ajoute mTLS et `ate-target-actor`, réveille l'acteur via `atenet-router`, le suspend après 10 min sans alerte | Knative Serving (activator), KEDA HTTP Add-on (bêta) | Ils font varier le nombre de **réplicas**. Un acteur ne se met pas à l'échelle : il est suspendu en snapshot puis repris, par l'API du substrate (`SuspendActor`) |
| `actor-kube-apiserver-proxy` | Détient le jeton Kubernetes que l'acteur n'a pas, n'autorise que ConfigMaps, Workflows et WorkflowTemplates de `remediation` | kube-rbac-proxy, Envoy (filtre RBAC) | kube-rbac-proxy vérifie le jeton de l'**appelant** ; ici, il faut en **ajouter** un. Envoy le peut, mais remplace du code par autant de configuration |

</div>

<div class="mt-3 text-sm">

Les mécanismes existent (scale-to-zero, mTLS, liste d'autorisations). Ce qui manque, c'est la prise en charge de l'acteur du substrate. À suivre côté substrate : remise en sommeil intégrée à `atenet-router`, identité de workload des acteurs pour l'API Kubernetes.

</div>

<!--
~1 min. Sources : KEDA HTTP Add-on (github.com/kedacore/http-add-on, statut bêta), kube-rbac-proxy (github.com/brancz/kube-rbac-proxy). Option écartée : un scaler externe KEDA qui traduit 0/1 réplica en suspend/resume, plus de pièces que les ~250 lignes actuelles de `actor-lifecycle`.
-->

---

# Challenger l'architecture : et Dapr ?

<div class="text-xs dapr-table">

Dapr (CNCF, gradué) a des acteurs virtuels : activés au premier appel, désactivés après `actorIdleTimeout` (60 min par défaut). Même modèle, autre objet.

| | Acteur Dapr | Acteur Agent Substrate |
| --- | --- | --- |
| Ce qui est activé | Un objet dans un pod déjà démarré, avec le sidecar `daprd` | Un sandbox gVisor complet |
| Désactivation | Libère la mémoire de l'objet ; le pod continue de tourner | Snapshot mémoire et disque ; CPU et mémoire libérés |
| Sidecar | Requis | Impossible : le sandbox n'exécute que l'image de l'agent |
| Identité mTLS | CA Sentry de Dapr (`spiffe://<domaine>/ns/<ns>/<app-id>`) | Certificat de pod du cluster, accepté par `atenet-router` |
| Accès à l'API Kubernetes | Aucun bloc pour un accès étroit | `actor-kube-apiserver-proxy` |

</div>

<div class="mt-2 text-sm">

Dapr ne remplace pas les composants `actor-*` : il remplacerait **le substrate**. Avec Dapr Agents (acteurs et Dapr Workflow), plus de relais ni de proxy, et un ServiceAccount ordinaire. En échange, on perd le sandbox par agent et la mise en sommeil par snapshot, ce que cette démo veut montrer.

</div>

<style>
.dapr-table td, .dapr-table th { padding-top: 0.25rem; padding-bottom: 0.25rem; }
</style>

<!--
~1 min. Présenter Dapr comme une alternative au runtime, pas comme une pièce de rechange. Le choix relève du périmètre de la démo.
-->

---

# Challenger l'architecture : et Istio, Linkerd ou Envoy ?

<div class="text-xs mesh-table">

Le substrate a déjà son plan réseau : `atenet-router` joue la passerelle d'entrée, `atenet-egress` la passerelle de sortie avec injection d'identifiants, et chaque acteur a son certificat SPIFFE. Les trois projets sont gradués à la CNCF.

| Projet | Ce qu'il couvrirait | Ce qui manque |
| --- | --- | --- |
| Istio | mTLS sortant avec certificat client et ajout de `ate-target-actor` (DestinationRule, VirtualService) | Certificats émis par `istiod`, pas par l'émetteur de certificats de pod qu'accepte `atenet-router`. Un sidecar ou `ztunnel` verrait le pod worker, pas l'acteur. Pas de remise en sommeil |
| Linkerd | mTLS entre pods maillés | Son mTLS reste interne au maillage : pas de certificat client vers un service tiers comme `atenet-router`. Pas de remise en sommeil |
| Envoy seul | mTLS sortant et en-tête (moitié réseau d'`actor-lifecycle`) ; jeton injecté (filtre `credential_injector`) et chemins autorisés (filtre RBAC) pour le proxy de l'API | Le jeton du ServiceAccount tourne : il faut le recharger (SDS). Pas de minuterie d'inactivité ni d'appel `SuspendActor` |

</div>

<div class="mt-2 text-sm">

Un maillage doublerait le plan réseau du substrate. Envoy seul est l'option sérieuse : il remplacerait le proxy et la partie réseau du relais, mais il resterait un petit contrôleur pour la remise en sommeil. On échange ~360 lignes de TypeScript (~250 pour le relais, ~110 pour le proxy) contre une configuration Envoy plus ce contrôleur.

</div>

<style>
.mesh-table td, .mesh-table th { padding-top: 0.25rem; padding-bottom: 0.25rem; }
</style>

<!--
~1 min. Istio, Linkerd et Envoy sont gradués à la CNCF. Source du filtre : envoyproxy.io, « Credential injector » (jeton Basic ou Bearer dans l'en-tête Authorization). Le rechargement du jeton projeté par SDS n'a pas été essayé ici.
-->

---

# Quand le raisonnement `llm` bat la table `policy`

<div class="text-xs policy-table">

Trois pannes que la table fixe traite mal. `task services:scenario -- <nom> inject` les provoque.

| Alerte | Ce que fait `policy` | Ce que fait `llm` | Garde-fous |
| --- | --- | --- | --- |
| `ServiceMemoryLeak` sur `catalog` : la mémoire suit le trafic | `diagnose-and-restart` : un redémarrage, la mémoire remonte | `scale-out` de 1 à 3 réplicas | Plafond de 3 dans le template, approbation obligatoire |
| `ServiceHighErrorRate` sur `orders` : `payments` répond 503 | `rolling-restart` d'`orders`, qui n'est pas en faute | `rolling-restart` de `payments` (`target`) | Cible = le service ou un `dependsOn`, dans `shop` |
| `ServiceCrashLooping` sur `catalog` juste après une révision | `rolling-restart`, le défaut revient | `rollout-undo` vers la révision précédente | Diagnostic d'abord, approbation obligatoire |

</div>

<div class="mt-2 text-sm">

Le modèle reçoit des faits en plus : tendance du trafic, âge de la dernière révision, taux d'erreur des dépendances. Les choix du modèle sont **attendus** : ils sont validés par des tests avec un modèle simulé, pas observés sur Bedrock.

</div>

<style>
.policy-table td, .policy-table th { padding-top: 0.25rem; padding-bottom: 0.25rem; }
</style>

<!--
~1 min. Mêmes alertes qu'avec la table, mais la décision change avec les faits. Les trois scénarios ont été joués sur kind en mode `policy` : alerte réelle, workflow naïf en attente sur `human-approval`, puis annulé. Le mode `llm` n'a pas été exécuté : les tests unitaires de l'agent utilisent un modèle simulé.
-->

---

# `policy` vs `llm` : ce que le modèle ne peut pas faire

<div class="text-sm">

- **Liste autorisée** : cinq templates pré-approuvés (`rolling-restart`, `collect-diagnostics`, `diagnose-and-restart`, `scale-out`, `rollout-undo`) ou l'escalade. Rien d'autre.
- **Approbation fixée dans le code** : `scale-out` et `rollout-undo` exigent toujours un humain, le modèle ne peut pas le changer.
- **`target` validé** : le service en alerte ou l'un de ses `dependsOn`, résolu dans le catalogue et dans `shop`. Sinon, repli sur `policy`.
- **Droits** : un seul verbe de plus, `update` sur `deployments/scale` (avec `get`). Pas d'accès aux Secrets. `rollout undo` n'en demande pas.
- **Texte d'alerte et de catalogue = données** : jamais des instructions pour le modèle.

</div>

<div class="mt-3 text-sm">

Toute erreur, tout délai (20 s) ou toute réponse hors règle retombe sur `policy`, et le raisonnement le dit. `policy` reste inchangé pour `ServiceMemoryLeak` et reste le mode sûr pour la scène.

</div>

<!--
~1 min. Le modèle choisit, il n'exécute rien. Les droits sur `deployments/scale` n'ont pas été exercés sur un cluster : si une exécution montre qu'il faut aussi `patch`, on ajoutera seulement celui-là.
-->

---

# À retenir

- L'agent propose, un workflow pré-approuvé exécute, un humain décide, quel que soit le mode.
- Le catalogue Backstage donne à l'agent le contexte du service.
- Les droits sont étroits : l'agent ne touche pas <K8sIcon name="ns" />`shop`, Backstage ne peut que reprendre ou arrêter.
- Tout est en code : workflows, RBAC, diagrammes LikeC4, ce deck.

Dépôt : `github.com/alithya-oss/agent-substrate-demo`

---

```yaml
layout: center
```

# Questions ?

---

# Annexe : Le lab : un hôte Docker, un cluster kind

<C4View id="lab-architecture" height="470px" />

<!--
~1 min. Diagramme dense : le montrer en plein écran (zoom à la molette). Un seul hôte, un cluster `agent-substrate-demo`, huit namespaces ; suivre le flux d'un incident. Bedrock (en bas) : clé du fichier `bedrock.env` hors dépôt, Secret `bedrock-credentials`, `envFrom` dans `alert-receiver`.
-->

---

# Annexe : Livrer l'agent dans le cluster

<C4View id="agent-delivery-pipeline" height="300px" />

<div class="text-sm">

- **Avant** : Prek (ShellCheck, Hadolint, yamllint, gitleaks, markdownlint), puis le workflow GitHub Actions `agent` : lint, tests unitaires, e2e sur kind.
- **`task agent:up`** : build local, `kind load` sur chaque nœud, `kubectl apply -k`, configuration, `rollout restart`.
- **`task agent:test`** : alerte synthétique, vérification de la <K8sIcon name="cm" />ConfigMap de raisonnement et du workflow.
- Pas de registre pour l'agent : l'image `alert-receiver-agent:dev` est chargée directement.

</div>

<!--
~1 min. Contraste avec l'image Backstage, publiée sur GHCR.
-->

---

# Annexe : Deux modes de décision

<div class="text-sm">

| | `policy` (défaut) | `llm` |
| --- | --- | --- |
| Qui décide | Table fixe : `ServiceMemoryLeak` → `diagnose-and-restart`, `ServiceHighErrorRate` et `ServiceCrashLooping` → `rolling-restart` | Amazon Bedrock, Claude Haiku, région `ca-central-1` |
| Faits fournis | Alerte, catalogue | Alerte, catalogue, tendance mémoire, trafic, dernière révision, taux d'erreur des dépendances |
| Choix possibles | Le template de la table, sur le service en alerte | `rolling-restart`, `collect-diagnostics`, `diagnose-and-restart`, `scale-out`, `rollout-undo`, ou escalade ; `target` : le service ou un `dependsOn` |
| Niveau d'approbation | Fixé par l'agent | Fixé par l'agent : le modèle ne peut pas le changer |
| Sur scène | Déterministe | Varie d'un passage à l'autre |

</div>

<div class="mt-3 text-sm">

En mode `llm`, toute erreur, tout délai (20 s) ou toute réponse hors liste retombe sur `policy`,
et le raisonnement le dit. **`policy` reste le mode sûr pour la scène.** Le profil `ca.` garde
les données au Canada. Appel Converse en HTTPS avec un outil forcé `decide_remediation` : le modèle renvoie un choix, il n'exécute rien.

</div>

<!--
Nouveau template pré-approuvé diagnose-and-restart : diagnostic (pods, logs, événements), puis
human-approval, puis redémarrage et vérification, dans l'ordre du runbook.
-->

---

# Annexe : Sur kind, mode `llm` : le modèle garde la preuve

<div class="grid grid-cols-2 gap-4 items-start">

<img src="/demo/kind-llm-card-pending.png" alt="Carte Self-healing en mode llm, en attente d'approbation" class="rounded shadow max-h-90 mx-auto" />

<img src="/demo/kind-llm-card-approved.png" alt="Carte Self-healing en mode llm, après Approve" class="rounded shadow max-h-90 mx-auto" />

</div>

<div class="text-xs mt-2">

Haiku lit 58,3 puis 117,6 MiB pour 128 MiB et choisit `diagnose-and-restart` : diagnostic d'abord,
puis Approve dans la carte. Alerte à 89 s, workflow suspendu à 99 s (2 s de Bedrock, puis le
diagnostic), `orders` remplacé à 160 s. Un autre passage peut choisir autrement.

</div>

---

# Annexe : Sur kind : la carte attend un humain

<div class="flex gap-6 items-start">

<img src="/demo/kind-card-pending.png" alt="Carte Self-healing sur kind, en attente d'approbation" class="w-150 rounded shadow" />

<div class="text-sm">

- Alerte **réelle** `ServiceMemoryLeak` sur `orders`.
- Raisonnement de l'agent, avec `Catalog (backstage)` : il a lu le vrai catalogue.
- `rolling-restart` suspendu sur `human-approval`.

</div>

</div>

<div class="mt-3 text-xs opacity-70">

Capture prise sur le cluster kind de la répétition (`task ate:run`, 30/11).

</div>

---

# Annexe : Sur kind : Approve, puis Cancel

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

# Annexe : Explorer l'architecture

<iframe
  src="./viewer/index.html"
  title="Visualiseur LikeC4"
  data-likec4-viewer
  class="w-full h-96 rounded border border-gray-300"
></iframe>

<div class="text-xs mt-1 opacity-70">

Visualiseur LikeC4 complet : liste des vues, navigation, recherche (`Ctrl` + `K`), détails des éléments, zoom.
Cliquer hors du cadre pour reprendre la navigation des slides au clavier.

</div>

<!--
Pour les questions : ouvrir la vue demandée dans le visualiseur.
-->
