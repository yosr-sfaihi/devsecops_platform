output "ci_role_arn" {
  description = "CI pipeline role (GitHub OIDC)."
  value       = aws_iam_role.ci.arn
}

output "deployer_role_arn" {
  description = "Kubernetes deployer role."
  value       = aws_iam_role.deployer.arn
}

output "app_role_arn" {
  description = "IRSA role of the application."
  value       = aws_iam_role.app.arn
}

output "eks_cluster_role_arn" {
  description = "EKS control-plane role."
  value       = aws_iam_role.eks_cluster.arn
}

output "eks_node_role_arn" {
  description = "EKS worker node role."
  value       = aws_iam_role.eks_node.arn
}

output "permissions_boundary_arn" {
  description = "Permissions boundary policy ARN."
  value       = aws_iam_policy.boundary.arn
}
