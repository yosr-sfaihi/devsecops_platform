output "kms_key_arn" {
  description = "ARN of the platform KMS key."
  value       = aws_kms_key.this.arn
}

output "app_bucket_name" {
  description = "Application data bucket."
  value       = aws_s3_bucket.this["app"].bucket
}

output "app_bucket_arn" {
  description = "Application data bucket ARN."
  value       = aws_s3_bucket.this["app"].arn
}

output "state_bucket_name" {
  description = "Terraform state bucket."
  value       = aws_s3_bucket.this["tfstate"].bucket
}

output "lock_table_name" {
  description = "DynamoDB table used for state locking."
  value       = aws_dynamodb_table.tf_locks.name
}
