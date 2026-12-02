variable "name" {
  description = "Name prefix."
  type        = string
}

variable "github_repository" {
  description = "owner/repo allowed to assume the CI role."
  type        = string
}

variable "ecr_repository_arn" {
  description = "ARN of the only ECR repository the CI may push to."
  type        = string
}

variable "app_bucket_arn" {
  description = "ARN of the application bucket."
  type        = string
}

variable "kms_key_arn" {
  description = "ARN of the platform KMS key."
  type        = string
}

variable "eks_cluster_arn" {
  description = "ARN of the EKS cluster the deployer may describe."
  type        = string
}

variable "cluster_oidc_issuer" {
  description = "OIDC issuer URL of the cluster (IRSA)."
  type        = string
}

variable "app_namespace" {
  description = "Kubernetes namespace of the application."
  type        = string
}

variable "app_service_account" {
  description = "Kubernetes ServiceAccount bound to the application IAM role."
  type        = string
}
