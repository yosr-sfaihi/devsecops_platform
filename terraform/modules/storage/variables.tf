variable "name" {
  description = "Name prefix."
  type        = string
}

variable "force_destroy" {
  description = "Allow terraform destroy to delete non-empty buckets (demo only)."
  type        = bool
  default     = true
}
