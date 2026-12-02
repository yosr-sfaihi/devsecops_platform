variable "project" {
  description = "Project name, used as a prefix for every resource."
  type        = string
  default     = "devsecops-gitops"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,20}$", var.project))
    error_message = "project must be 3-21 chars, lowercase letters, digits and dashes."
  }
}

variable "environment" {
  description = "Deployment environment."
  type        = string
  default     = "dev"

  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "environment must be one of: dev, staging, prod."
  }
}

variable "aws_region" {
  description = "AWS region."
  type        = string
  default     = "eu-west-3"
}

variable "use_localstack" {
  description = "Target LocalStack instead of a real AWS account."
  type        = bool
  default     = true
}

variable "localstack_endpoint" {
  description = "LocalStack edge endpoint."
  type        = string
  default     = "http://localhost:4566"
}

variable "vpc_cidr" {
  description = "CIDR block of the VPC."
  type        = string
  default     = "10.20.0.0/16"

  validation {
    condition     = can(cidrnetmask(var.vpc_cidr))
    error_message = "vpc_cidr must be a valid IPv4 CIDR."
  }
}

variable "az_count" {
  description = "Number of availability zones to spread subnets across."
  type        = number
  default     = 2

  validation {
    condition     = var.az_count >= 2 && var.az_count <= 3
    error_message = "az_count must be 2 or 3 (high availability)."
  }
}

variable "enable_nat_gateway" {
  description = "Create a NAT gateway for private subnets (costs money on real AWS)."
  type        = bool
  default     = false
}

variable "enable_ecr" {
  description = "Create the ECR repository (LocalStack Pro or real AWS)."
  type        = bool
  default     = false
}

variable "enable_eks" {
  description = "Create the EKS cluster (LocalStack Pro or real AWS). Locally, kind/k3s is used."
  type        = bool
  default     = false
}

variable "github_repository" {
  description = "GitHub repository allowed to assume the CI role through OIDC (owner/repo)."
  type        = string
  default     = "my-github-user/devsecops-gitops-platform"

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repository))
    error_message = "github_repository must look like owner/repo."
  }
}

variable "eks_cluster_version" {
  description = "Kubernetes version of the EKS cluster."
  type        = string
  default     = "1.31"
}

variable "eks_public_access_cidrs" {
  description = "CIDRs allowed to reach the public EKS API endpoint (empty = private only)."
  type        = list(string)
  default     = []
}

variable "extra_tags" {
  description = "Additional tags applied to every resource."
  type        = map(string)
  default     = {}
}
