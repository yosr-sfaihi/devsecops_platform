variable "name" {
  description = "Cluster name."
  type        = string
}

variable "cluster_version" {
  description = "Kubernetes version."
  type        = string
}

variable "subnet_ids" {
  description = "Private subnets for the control-plane ENIs and the nodes."
  type        = list(string)
}

variable "kms_key_arn" {
  description = "KMS key for secrets encryption and logs."
  type        = string
}

variable "cluster_role_arn" {
  description = "EKS control-plane IAM role."
  type        = string
}

variable "node_role_arn" {
  description = "Worker node IAM role."
  type        = string
}

variable "deployer_role_arn" {
  description = "IAM role mapped to the inventory-deployers Kubernetes group."
  type        = string
}

variable "public_access_cidrs" {
  description = "CIDRs allowed on the public API endpoint; empty disables it."
  type        = list(string)
  default     = []
}

variable "instance_types" {
  description = "Node instance types."
  type        = list(string)
  default     = ["t3.medium"]
}
