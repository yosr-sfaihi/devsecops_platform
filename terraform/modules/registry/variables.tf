variable "name" {
  description = "Repository name."
  type        = string
}

variable "kms_key_arn" {
  description = "KMS key used to encrypt image layers."
  type        = string
}

variable "push_role_arns" {
  description = "Roles allowed to push (CI)."
  type        = list(string)
}

variable "pull_role_arns" {
  description = "Roles allowed to pull only (EKS nodes)."
  type        = list(string)
}

variable "keep_last_images" {
  description = "Number of images kept by the lifecycle policy."
  type        = number
  default     = 30
}
