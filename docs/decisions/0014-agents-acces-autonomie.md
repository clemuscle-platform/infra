# 0014 — Agents : lecture seule, écriture par Git, règles d'autonomie, alertes → tickets

**Statut** : proposée · 2026-11-15

## Accès en lecture
- Le ServiceAccount `platform-agents/agent-reader` est lié au ClusterRole `agent-reader`. Ses règles sont explicites (pas de `*`) :
  - `get`, `list` et `watch` sur les ressources des groupes de base (sans `secrets`), `apps`, `batch`, `networking.k8s.io`, `policy`, `autoscaling`, `storage.k8s.io`, `apiextensions.k8s.io`, `admissionregistration.k8s.io`, `events.k8s.io` et `metrics.k8s.io` ;
  - les mêmes verbes sur les CRD de la plateforme : `*.toolkit.fluxcd.io`, `fluxcd.controlplane.io`, `cert-manager.io`, `postgresql.cnpg.io`, `barmancloud.cnpg.io` et `upgrade.cattle.io` ;
  - `pods/log` en `get`.
  Il n'a **aucun droit** sur `secrets`, `pods/exec`, `pods/attach`, `pods/portforward`, `serviceaccounts/token`, ni sur `impersonate`.
- Un test automatisé vérifie le rôle : `kubectl auth can-i --as=system:serviceaccount:platform-agents:agent-reader` sur une matrice de cas, lancé par `make test-rbac`, en lecture seule.
- Kubeconfig d'agent : jeton de 24 h, obtenu par `kubectl create token agent-reader --duration=24h` dans `make agent-kubeconfig`.
- Serveur MCP : `flux-operator-mcp serve --read-only --kubeconfig ~/.kube/agent-reader.yaml`, déclaré dans `.mcp.json` à la racine des dépôts.

## Écriture par Git
- Une GitHub App `platform-agents` a les droits : Contents RW, Pull requests RW, Issues RW, Checks R, Metadata R, sans administration ni workflows. Elle est installée sur l'organisation.
- Une GitHub App distincte, `platform-flux`, a les droits Contents R et Packages R. Flux l'utilise.

## Règles d'autonomie (appliquées par la CI et la protection des branches)
| Situation | Comportement |
|---|---|
| PR d'application, tous les contrôles verts, pas de `needs-human` | auto-merge (squash) |
| Plan OpenTofu avec `delete` ou `replace` | contrôle `tofu-destroy-guard` en échec ; il faut l'approbation de `@clemuscle-platform/platform-admins` |
| Migration SQL destructive | contrôle `migration-guard` en échec ; même approbation |
| Changement de version mineure dans `cluster/hetzner/upgrades/` | contrôle `k3s-minor-guard` en échec ; même approbation |
| PR sur `infra` | fusion par l'agent dès que `validate` et `k3s-gate` passent (révision du 2026-12-04) |
| PR sur `infra` qui ajoute **uniquement** une déclaration d'application conforme au modèle (auteur `clemuscle-platform-bot`, `egress: none`, niveaux staging et prod) | approbation par le workflow `declaration-auto` (lancé par `new-app.sh`, App CI) puis fusion automatique quand `validate` et `k3s-gate` passent ; tout écart (sortie Internet, modification d'une déclaration existante, autre fichier) repasse par un humain |

## Alertes → tickets (alert-bridge)
- Un petit service maison (Go, image distroless, environ 15 Mo de RAM) tourne dans `platform-ops`. Il reçoit les webhooks :
  - d'OpenObserve (alertes SLO, journaux d'erreur, échec de sauvegarde) ;
  - de Flux (`Provider` de type `generic-hmac` pour les échecs de réconciliation) ;
  - d'UptimeRobot (exposé publiquement sur `hooks.${cluster_domain}/uptimerobot`, avec un secret dans l'en-tête).
- Il calcule une empreinte (`source + alerte + application`), cherche un ticket ouvert qui porte le label `fp:<empreinte>`, puis le commente ou crée un ticket dans le dépôt de l'application (ou dans `infra`). Labels posés : `incident`, `sev:<n>`, `app:<nom>`. Une alerte résolue fait l'objet d'un commentaire, et le ticket est fermé après 1 h sans récidive.
- Il s'authentifie par la GitHub App `platform-alerts` (droit Issues RW uniquement) et génère un jeton d'installation à chaque appel.
- En local, il est en mode `dry-run` : il écrit les tickets dans ses journaux, sans appel à GitHub.

## Révision du 2026-12-04 : déclarations automatiques
Objectif : un agent crée et déploie une application de bout en bout sans clic humain.
- `.github/workflows/declaration-auto.yml` (lancé par `new-app.sh` en `workflow_dispatch` sur `main`) exécute `scripts/check-declaration.sh` **dans sa version de `main`**, sans extraire le code de la PR.
- `CODEOWNERS` ne couvre plus `cluster/apps/` ; la règle de `main` exige toujours une approbation, que seuls un humain ou ce workflow peuvent donner.
- La clé de l'App CI est un secret de l'environnement `declaration-auto`, limité à la branche `main` (`scripts/github-guardrails.sh infra`).
- Limite connue : l'App `clemuscle-platform-bot` a `administration: write` sur tous les dépôts, `infra` compris. Elle pourrait donc modifier les règles d'`infra`. Ces garde-fous protègent des erreurs d'un agent, pas d'un agent malveillant. Piste : retirer `infra` de l'installation du bot et passer la PR de déclaration par une App dédiée sans droit d'administration.

## Révision du 2026-12-04 (2) : infra 100 % autonome
Décision de l'utilisateur : plus aucune approbation humaine sur `infra`. La règle de `main` (`github/rulesets/infra-main.json`) exige toujours une PR et les contrôles `validate` et `k3s-gate`, mais plus de relecture. Les agents fusionnent eux-mêmes, y compris les retraits d'application et les changements de règles de sécurité.
Restent humains : les environnements protégés `hetzner-destroy` (destruction OpenTofu) et `k3s-minor` (montée de version mineure), `destructive-migration` dans les dépôts d'application, et toute dépense.
Risque accepté : une erreur d'agent sur la plateforme passe sans relecture ; la CI et l'historique Git (retour arrière par PR) sont les filets.

## Conséquences
- Les agents prennent les tickets `incident` en priorité. La procédure est dans `CLAUDE.md` et dans `runbooks/boucles-exploitation.md`.
