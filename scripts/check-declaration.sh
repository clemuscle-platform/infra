#!/usr/bin/env bash
# Dit si une PR sur infra est STRICTEMENT une nouvelle déclaration d'application conforme au modèle
# (ADR-0014). Utilisé par .github/workflows/declaration-auto.yml, toujours dans sa version de main.
# Conditions, toutes requises :
#   - PR ouverte vers main, auteur clemuscle-platform-bot[bot] ;
#   - exactement deux fichiers : cluster/apps/<nom>.yaml (ajouté) et cluster/apps/kustomization.yaml
#     (une seule ligne ajoutée, « - <nom>.yaml », aucune supprimée) ;
#   - <nom>.yaml identique au modèle hello.yaml de main où « hello » devient <nom>
#     (donc egress none, niveaux staging et prod : tout écart repasse par un humain) ;
#   - le dépôt <org>/<nom> existe et son platform.yaml porte le nom <nom>.
# Usage : scripts/check-declaration.sh <numéro de PR>   (GH_TOKEN requis)
# Sortie : « auto=true » ou « auto=false » sur la dernière ligne, avec la raison ; code 0 dans les deux cas.
set -euo pipefail

PR=${1:?usage: $0 <numéro de PR>}
ORG=${GITHUB_ORG:-clemuscle-platform}
REPO="$ORG/infra"
ROOT=$(cd "$(dirname "$0")/.." && pwd)
BOT="clemuscle-platform-bot[bot]"

non() { echo "refus : $*"; echo "auto=false"; exit 0; }

pr=$(gh api "repos/$REPO/pulls/$PR")
[[ $(jq -r .state <<<"$pr") == open ]] || non "PR fermée"
[[ $(jq -r .base.ref <<<"$pr") == main ]] || non "base différente de main"
[[ $(jq -r .user.login <<<"$pr") == "$BOT" ]] || non "auteur $(jq -r .user.login <<<"$pr") (seul $BOT est accepté)"
[[ $(jq -r .head.repo.full_name <<<"$pr") == "$REPO" ]] || non "PR depuis un fork"
sha=$(jq -r .head.sha <<<"$pr")

files=$(gh api "repos/$REPO/pulls/$PR/files" --paginate)
[[ $(jq length <<<"$files") == 2 ]] || non "$(jq length <<<"$files") fichiers modifiés (2 attendus)"
nouveau=$(jq -r '.[] | select(.filename != "cluster/apps/kustomization.yaml") | .filename' <<<"$files")
[[ $nouveau =~ ^cluster/apps/([a-z][a-z0-9-]{1,19})\.yaml$ ]] || non "fichier inattendu : $nouveau"
NAME=${BASH_REMATCH[1]}
[[ $NAME != hello ]] || non "le modèle hello ne se redéclare pas"
[[ $(jq -r --arg f "$nouveau" '.[] | select(.filename == $f) | .status' <<<"$files") == added ]] \
  || non "$nouveau n'est pas un nouveau fichier"

kusto=$(jq -c '.[] | select(.filename == "cluster/apps/kustomization.yaml")' <<<"$files")
[[ -n $kusto ]] || non "kustomization.yaml non modifié"
[[ $(jq -r .additions <<<"$kusto") == 1 && $(jq -r .deletions <<<"$kusto") == 0 ]] \
  || non "kustomization.yaml : une seule ligne ajoutée attendue"
grep -qxF "+  - $NAME.yaml" <<<"$(jq -r .patch <<<"$kusto")" || non "kustomization.yaml : ligne « - $NAME.yaml » absente"

attendu=$(sed "s/hello/$NAME/g" "$ROOT/cluster/apps/hello.yaml")
recu=$(gh api "repos/$REPO/contents/$nouveau?ref=$sha" -H "Accept: application/vnd.github.raw")
[[ $recu == "$attendu" ]] || non "$nouveau diffère du modèle (egress, niveaux ou autre champ modifié)"

app=$(gh api "repos/$ORG/$NAME/contents/platform.yaml" -H "Accept: application/vnd.github.raw" 2>/dev/null) \
  || non "dépôt $ORG/$NAME ou son platform.yaml introuvable"
[[ $(sed -n 's/^name: *//p' <<<"$app") == "$NAME" ]] || non "platform.yaml de $ORG/$NAME ne porte pas le nom $NAME"

echo "déclaration conforme : $NAME"
echo "auto=true"
