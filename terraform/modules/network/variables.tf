variable "name" {
  description = "Name prefix."
  type        = string
}

variable "vpc_cidr" {
  description = "VPC CIDR block."
  type        = string
}

variable "azs" {
  description = "Availability zones used for the subnets."
  type        = list(string)
}

variable "enable_nat_gateway" {
  description = "Create a single NAT gateway for the private subnets."
  type        = bool
  default     = false
}

variable "kms_key_arn" {
  description = "KMS key used to encrypt the flow-logs log group."
  type        = string
}
