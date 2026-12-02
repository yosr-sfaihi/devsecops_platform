#!/usr/bin/env bash
# Kubernetes RBAC test matrix using `kubectl auth can-i` + impersonation.
set -uo pipefail
fails=0
t() { # expected(yes|no) description -- can-i args...
  local exp="$1" desc="$2"; shift 2
  local got; got=$(kubectl auth can-i "$@" 2>/dev/null); got=${got:-no}
  local mark="\033[32mPASS\033[0m"; [ "$got" != "$exp" ] && { mark="\033[31mFAIL\033[0m"; fails=$((fails+1)); }
  printf "  [%b] %-62s can-i=%-3s (attendu %s)\n" "$mark" "$desc" "$got" "$exp"
}
DEP=(--as=jane.deployer --as-group=inventory-deployers)
VIEW=(--as=bob.viewer --as-group=inventory-viewers)
APP=(--as=system:serviceaccount:inventory-dev:inventory-api)

echo "Groupe inventory-deployers (role IAM k8s-deployer via EKS access entry)"
t yes "lister les pods (inventory-dev)"             "${DEP[@]}" list pods -n inventory-dev
t yes "lire les logs des pods (inventory-dev)"      "${DEP[@]}" get pods --subresource=log -n inventory-dev
t yes "scale d'urgence du Deployment (inventory-dev)" "${DEP[@]}" patch deployments.apps --subresource=scale -n inventory-dev
t no  "modifier le Deployment (passe par Git/ArgoCD)" "${DEP[@]}" patch deployments.apps -n inventory-dev
t no  "supprimer un Deployment"                     "${DEP[@]}" delete deployments.apps -n inventory-dev
t no  "lire les Secrets"                            "${DEP[@]}" get secrets -n inventory-dev
t no  "exec dans un pod"                            "${DEP[@]}" create pods --subresource=exec -n inventory-dev
t no  "creer un RoleBinding (escalade)"             "${DEP[@]}" create rolebindings -n inventory-dev
t yes "lire les pods en prod (lecture seule)"       "${DEP[@]}" list pods -n inventory-prod
t no  "scale en prod"                               "${DEP[@]}" patch deployments.apps --subresource=scale -n inventory-prod
t no  "lire kube-system"                            "${DEP[@]}" list pods -n kube-system

echo "Groupe inventory-viewers (ClusterRole lecture seule via RoleBinding)"
t yes "lister deployments (inventory-prod)"         "${VIEW[@]}" list deployments -n inventory-prod
t yes "lister les namespaces (ClusterRoleBinding)"  "${VIEW[@]}" list namespaces
t no  "lire les logs (non accorde)"                 "${VIEW[@]}" get pods --subresource=log -n inventory-prod
t no  "lire les Secrets"                            "${VIEW[@]}" get secrets -n inventory-prod
t no  "supprimer un pod"                            "${VIEW[@]}" delete pods -n inventory-prod
t no  "lire les nodes (cluster)"                    "${VIEW[@]}" list nodes

echo "ServiceAccount inventory-api (application)"
t yes "lire SA PROPRE ConfigMap"                    "${APP[@]}" get configmaps/inventory-api-config -n inventory-dev
t no  "lire une autre ConfigMap"                    "${APP[@]}" get configmaps/kube-root-ca.crt -n inventory-dev
t no  "lister les ConfigMaps"                       "${APP[@]}" list configmaps -n inventory-dev
t no  "lire les Secrets"                            "${APP[@]}" get secrets -n inventory-dev
t no  "lister les pods"                             "${APP[@]}" list pods -n inventory-dev
t no  "creer des pods"                              "${APP[@]}" create pods -n inventory-dev

echo "Utilisateur sans groupe"
t no  "lister les pods (inventory-dev)"             --as=mallory list pods -n inventory-dev

echo; [ $fails -eq 0 ] && echo "RBAC: all checks passed" || { echo "$fails check(s) FAILED"; exit 1; }
