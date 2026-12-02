terraform {
  required_version = ">= 1.6.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.80"
    }
  }

  # Local state by default (LocalStack demo). For real AWS, copy backend.tf.example
  # to backend.tf (S3 state + DynamoDB lock created by the `storage` module).
}
