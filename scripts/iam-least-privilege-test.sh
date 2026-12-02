#!/usr/bin/env bash
# Least-privilege test matrix on the roles deployed by Terraform.
# Usage:
#   scripts/iam-least-privilege-test.sh                      # LocalStack, offline evaluator (default)
#   scripts/iam-least-privilege-test.sh --simulator aws      # real AWS, official IAM policy simulator
set -uo pipefail
MODE=evaluator; [ "${1:-}" = "--simulator" ] && { MODE=simulator; shift; }
AWS="${1:-scripts/aws-local.sh}"
echo "Moteur d'evaluation : $MODE   (CLI : $AWS)"
ACC=$($AWS sts get-caller-identity --query Account --output text)
P="arn:aws:iam::${ACC}:role/devsecops-gitops-dev"
REPO="arn:aws:ecr:eu-west-3:${ACC}:repository/devsecops-gitops/inventory-api"
OTHER_REPO="arn:aws:ecr:eu-west-3:${ACC}:repository/other-team/payments"
BUCKET="arn:aws:s3:::devsecops-gitops-dev-app-data-${ACC}"
CLUSTER="arn:aws:eks:eu-west-3:${ACC}:cluster/devsecops-gitops-dev"
fails=0
check() { # role action resource expected
  local got
  if [ "$MODE" = simulator ]; then
    got=$($AWS iam simulate-principal-policy --policy-source-arn "$P-$1" \
          --action-names "$2" --resource-arns "$3" --query 'EvaluationResults[0].EvalDecision' --output text)
  else
    got=$(python3 "$(dirname "$0")/iam_policy_eval.py" "devsecops-gitops-dev-$1" "$2" "$3" $AWS)
  fi
  local ok="DENIED"; [ "$got" = "allowed" ] && ok="ALLOWED"
  local mark="\033[32mPASS\033[0m"; [ "$ok" != "$4" ] && { mark="\033[31mFAIL\033[0m"; fails=$((fails+1)); }
  printf "  [%b] %-17s %-25s %-48s -> %-7s %s\n" "$mark" "$1" "$2" "$(echo "${3##*:}" | sed "s/-000000000000//")" "$ok" "($got)"
}
echo "Role CI (GitHub OIDC) : push sur UN seul repo ECR, rien d'autre"
check ci-pipeline       ecr:PutImage              "$REPO"               ALLOWED
check ci-pipeline       ecr:GetAuthorizationToken "*"                   ALLOWED
check ci-pipeline       ecr:PutImage              "$OTHER_REPO"         DENIED
check ci-pipeline       ecr:DeleteRepository      "$REPO"               DENIED
check ci-pipeline       eks:DescribeCluster       "$CLUSTER"            DENIED
check ci-pipeline       s3:GetObject              "$BUCKET/inventory/x" DENIED
check ci-pipeline       iam:CreateUser            "*"                   DENIED
echo "Role k8s-deployer : DescribeCluster uniquement (droits K8s via RBAC)"
check k8s-deployer      eks:DescribeCluster       "$CLUSTER"            ALLOWED
check k8s-deployer      eks:DeleteCluster         "$CLUSTER"            DENIED
check k8s-deployer      ecr:PutImage              "$REPO"               DENIED
echo "Role app (IRSA) : lecture/ecriture sous le prefixe inventory/ d'UN bucket"
check app-inventory-api s3:GetObject              "$BUCKET/inventory/report.json" ALLOWED
check app-inventory-api s3:PutObject              "$BUCKET/inventory/report.json" ALLOWED
check app-inventory-api s3:GetObject              "$BUCKET/secrets/db.txt"        DENIED
check app-inventory-api s3:DeleteObject           "$BUCKET/inventory/report.json" DENIED
check app-inventory-api ecr:PutImage              "$REPO"                         DENIED
echo; [ $fails -eq 0 ] && echo "Least privilege: all checks passed" || { echo "$fails check(s) FAILED"; exit 1; }
