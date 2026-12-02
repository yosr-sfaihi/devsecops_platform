output "vpc_id" {
  description = "ID of the VPC."
  value       = module.network.vpc_id
}

output "public_subnet_ids" {
  description = "Public subnet IDs."
  value       = module.network.public_subnet_ids
}

output "private_subnet_ids" {
  description = "Private subnet IDs."
  value       = module.network.private_subnet_ids
}

output "iam_roles" {
  description = "Least-privilege IAM roles created for the platform."
  value = {
    ci_pipeline  = module.iam.ci_role_arn
    k8s_deployer = module.iam.deployer_role_arn
    app_irsa     = module.iam.app_role_arn
    eks_cluster  = module.iam.eks_cluster_role_arn
    eks_node     = module.iam.eks_node_role_arn
  }
}

output "permissions_boundary_arn" {
  description = "Permissions boundary attached to every platform role."
  value       = module.iam.permissions_boundary_arn
}

output "app_bucket" {
  description = "Encrypted S3 bucket used by the application."
  value       = module.storage.app_bucket_name
}

output "tf_state_backend" {
  description = "Remote state backend resources (S3 bucket + DynamoDB lock table)."
  value = {
    bucket     = module.storage.state_bucket_name
    lock_table = module.storage.lock_table_name
  }
}

output "kms_key_arn" {
  description = "Customer-managed KMS key (rotation enabled)."
  value       = module.storage.kms_key_arn
}

output "ecr_repository_url" {
  description = "ECR repository URL (null when enable_ecr = false)."
  value       = var.enable_ecr ? module.registry[0].repository_url : null
}

output "eks_cluster_name" {
  description = "EKS cluster name (null when enable_eks = false)."
  value       = var.enable_eks ? module.eks[0].cluster_name : null
}
