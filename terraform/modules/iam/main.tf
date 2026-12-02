data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

locals {
  account_id  = data.aws_caller_identity.current.account_id
  partition   = data.aws_partition.current.partition
  oidc_host   = replace(var.cluster_oidc_issuer, "https://", "")
  github_oidc = "token.actions.githubusercontent.com"
}

###############################################################################
# Permissions boundary: the MAXIMUM any platform role can ever do, even if a
# broader policy is attached by mistake. Explicitly forbids IAM escalation.
###############################################################################
data "aws_iam_policy_document" "boundary" {
  statement {
    sid    = "AllowedServicesOnly"
    effect = "Allow"
    actions = [
      "ecr:*",
      "eks:Describe*",
      "eks:List*",
      "eks:AccessKubernetesApi",
      "s3:GetObject",
      "s3:PutObject",
      "s3:ListBucket",
      "kms:Decrypt",
      "kms:GenerateDataKey",
      "kms:DescribeKey",
      "logs:CreateLogStream",
      "logs:PutLogEvents",
      "ec2:Describe*",
      "ec2:CreateNetworkInterface",
      "ec2:DeleteNetworkInterface",
      "ec2:AssignPrivateIpAddresses",
      "ec2:UnassignPrivateIpAddresses",
      "sts:GetCallerIdentity",
    ]
    resources = ["*"]
  }

  statement {
    sid    = "DenyPrivilegeEscalation"
    effect = "Deny"
    actions = [
      "iam:*",
      "organizations:*",
      "account:*",
      "sts:AssumeRole",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_policy" "boundary" {
  name        = "${var.name}-permissions-boundary"
  description = "Upper bound for every role of the ${var.name} platform"
  policy      = data.aws_iam_policy_document.boundary.json
}

###############################################################################
# 1) CI pipeline role - GitHub Actions OIDC (no long-lived access keys)
#    Can ONLY push/pull images to ONE ECR repository. No cluster access at all:
#    deployments go through Git + ArgoCD (pull model).
###############################################################################
resource "aws_iam_openid_connect_provider" "github" {
  url             = "https://${local.github_oidc}"
  client_id_list  = ["sts.amazonaws.com"]
  thumbprint_list = ["6938fd4d98bab03faadb97b34396831e3780aea1"]
}

data "aws_iam_policy_document" "ci_assume" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.github_oidc}:aud"
      values   = ["sts.amazonaws.com"]
    }
    # Only the main branch of THIS repository can assume the role.
    condition {
      test     = "StringEquals"
      variable = "${local.github_oidc}:sub"
      values   = ["repo:${var.github_repository}:ref:refs/heads/main"]
    }
  }
}

resource "aws_iam_role" "ci" {
  name                 = "${var.name}-ci-pipeline"
  description          = "GitHub Actions: push images to ECR only"
  assume_role_policy   = data.aws_iam_policy_document.ci_assume.json
  permissions_boundary = aws_iam_policy.boundary.arn
  max_session_duration = 3600
}

data "aws_iam_policy_document" "ci" {
  statement {
    sid       = "EcrLogin"
    actions   = ["ecr:GetAuthorizationToken"] # API does not support resource scoping
    resources = ["*"]
  }

  statement {
    sid = "PushPullSingleRepository"
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:BatchGetImage",
      "ecr:CompleteLayerUpload",
      "ecr:DescribeImages",
      "ecr:DescribeImageScanFindings",
      "ecr:GetDownloadUrlForLayer",
      "ecr:InitiateLayerUpload",
      "ecr:PutImage",
      "ecr:UploadLayerPart",
    ]
    resources = [var.ecr_repository_arn]
  }

  statement {
    sid       = "UseKmsKeyForEcrLayers"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey", "kms:DescribeKey"]
    resources = [var.kms_key_arn]
  }
}

resource "aws_iam_role_policy" "ci" {
  name   = "ecr-push-single-repo"
  role   = aws_iam_role.ci.id
  policy = data.aws_iam_policy_document.ci.json
}

###############################################################################
# 2) Kubernetes deployer role - humans / ops, MFA required.
#    AWS side: only DescribeCluster (to build a kubeconfig). Kubernetes side:
#    mapped through an EKS access entry to the namespaced RBAC Role
#    "inventory-deployer" (see k8s/rbac).
###############################################################################
data "aws_iam_policy_document" "deployer_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "AWS"
      identifiers = ["arn:${local.partition}:iam::${local.account_id}:root"]
    }
    condition {
      test     = "Bool"
      variable = "aws:MultiFactorAuthPresent"
      values   = ["true"]
    }
  }
}

resource "aws_iam_role" "deployer" {
  name                 = "${var.name}-k8s-deployer"
  description          = "Describe the EKS cluster; K8s permissions come from RBAC"
  assume_role_policy   = data.aws_iam_policy_document.deployer_assume.json
  permissions_boundary = aws_iam_policy.boundary.arn
  max_session_duration = 3600
}

data "aws_iam_policy_document" "deployer" {
  statement {
    sid       = "DescribeOneCluster"
    actions   = ["eks:DescribeCluster"]
    resources = [var.eks_cluster_arn]
  }
}

resource "aws_iam_role_policy" "deployer" {
  name   = "eks-describe-cluster"
  role   = aws_iam_role.deployer.id
  policy = data.aws_iam_policy_document.deployer.json
}

###############################################################################
# 3) Application role - IRSA (IAM Roles for Service Accounts).
#    Only the "inventory-api" ServiceAccount of the "inventory" namespace can
#    assume it, and only for read/write under the app prefix of ONE bucket.
###############################################################################
resource "aws_iam_openid_connect_provider" "eks" {
  url             = var.cluster_oidc_issuer
  client_id_list  = ["sts.amazonaws.com"]
  thumbprint_list = ["9e99a48a9960b14926bb7f3b02e22da2b0ab7280"]
}

data "aws_iam_policy_document" "app_assume" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.eks.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:sub"
      values   = ["system:serviceaccount:${var.app_namespace}:${var.app_service_account}"]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:aud"
      values   = ["sts.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "app" {
  name                 = "${var.name}-app-inventory-api"
  description          = "IRSA role of the inventory-api ServiceAccount"
  assume_role_policy   = data.aws_iam_policy_document.app_assume.json
  permissions_boundary = aws_iam_policy.boundary.arn
}

data "aws_iam_policy_document" "app" {
  statement {
    sid       = "ListOwnPrefix"
    actions   = ["s3:ListBucket"]
    resources = [var.app_bucket_arn]
    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = ["inventory/*"]
    }
  }

  statement {
    sid       = "ReadWriteOwnPrefix"
    actions   = ["s3:GetObject", "s3:PutObject"]
    resources = ["${var.app_bucket_arn}/inventory/*"]
  }

  statement {
    sid       = "UseBucketKmsKey"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = [var.kms_key_arn]
  }
}

resource "aws_iam_role_policy" "app" {
  name   = "s3-app-prefix-rw"
  role   = aws_iam_role.app.id
  policy = data.aws_iam_policy_document.app.json
}

###############################################################################
# 4) EKS service roles (AWS managed policies required by EKS itself)
###############################################################################
data "aws_iam_policy_document" "eks_cluster_assume" {
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"]
    principals {
      type        = "Service"
      identifiers = ["eks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "eks_cluster" {
  name               = "${var.name}-eks-cluster"
  assume_role_policy = data.aws_iam_policy_document.eks_cluster_assume.json
}

resource "aws_iam_role_policy_attachment" "eks_cluster" {
  role       = aws_iam_role.eks_cluster.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/AmazonEKSClusterPolicy"
}

data "aws_iam_policy_document" "eks_node_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "eks_node" {
  name               = "${var.name}-eks-node"
  assume_role_policy = data.aws_iam_policy_document.eks_node_assume.json
}

resource "aws_iam_role_policy_attachment" "eks_node" {
  for_each = toset([
    "AmazonEKSWorkerNodePolicy",
    "AmazonEKS_CNI_Policy",
    "AmazonEC2ContainerRegistryReadOnly",
  ])
  role       = aws_iam_role.eks_node.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/${each.value}"
}
