locals {
  name = "${var.project}-${var.environment}"

  common_tags = merge({
    Project     = var.project
    Environment = var.environment
    ManagedBy   = "terraform"
    Repository  = var.github_repository
  }, var.extra_tags)
}

data "aws_availability_zones" "available" {
  state = "available"
}

module "network" {
  source = "./modules/network"

  name               = local.name
  vpc_cidr           = var.vpc_cidr
  azs                = slice(data.aws_availability_zones.available.names, 0, var.az_count)
  enable_nat_gateway = var.enable_nat_gateway
  kms_key_arn        = module.storage.kms_key_arn
}

module "storage" {
  source = "./modules/storage"

  name = local.name
}

module "registry" {
  source = "./modules/registry"
  count  = var.enable_ecr ? 1 : 0

  name             = "${var.project}/inventory-api"
  kms_key_arn      = module.storage.kms_key_arn
  push_role_arns   = [module.iam.ci_role_arn]
  pull_role_arns   = [module.iam.eks_node_role_arn]
  keep_last_images = 30
}

module "iam" {
  source = "./modules/iam"

  name                = local.name
  github_repository   = var.github_repository
  ecr_repository_arn  = "arn:aws:ecr:${var.aws_region}:${data.aws_caller_identity.current.account_id}:repository/${var.project}/inventory-api"
  app_bucket_arn      = module.storage.app_bucket_arn
  kms_key_arn         = module.storage.kms_key_arn
  eks_cluster_arn     = "arn:aws:eks:${var.aws_region}:${data.aws_caller_identity.current.account_id}:cluster/${local.name}"
  app_namespace       = "inventory-${var.environment}"
  app_service_account = "inventory-api"
  cluster_oidc_issuer = var.enable_eks ? module.eks[0].oidc_issuer_url : "https://oidc.eks.${var.aws_region}.amazonaws.com/id/LOCALDEMO0000000000000000000000"
}

module "eks" {
  source = "./modules/eks"
  count  = var.enable_eks ? 1 : 0

  name                = local.name
  cluster_version     = var.eks_cluster_version
  subnet_ids          = module.network.private_subnet_ids
  kms_key_arn         = module.storage.kms_key_arn
  cluster_role_arn    = module.iam.eks_cluster_role_arn
  node_role_arn       = module.iam.eks_node_role_arn
  deployer_role_arn   = module.iam.deployer_role_arn
  public_access_cidrs = var.eks_public_access_cidrs
}

data "aws_caller_identity" "current" {}
