# One root module, two targets:
#   - use_localstack = true  -> every AWS API call goes to LocalStack (http://localhost:4566)
#   - use_localstack = false -> real AWS account (credentials from env / SSO / OIDC)
locals {
  ls = var.use_localstack ? var.localstack_endpoint : null
}

provider "aws" {
  region = var.aws_region

  # Fake static credentials are ONLY used against LocalStack.
  access_key = var.use_localstack ? "test" : null
  secret_key = var.use_localstack ? "test" : null

  skip_credentials_validation = var.use_localstack
  skip_metadata_api_check     = var.use_localstack
  skip_requesting_account_id  = var.use_localstack
  s3_use_path_style           = var.use_localstack

  endpoints {
    ec2      = local.ls
    ecr      = local.ls
    eks      = local.ls
    iam      = local.ls
    kms      = local.ls
    logs     = local.ls
    s3       = local.ls
    sts      = local.ls
    dynamodb = local.ls
  }

  default_tags {
    tags = local.common_tags
  }
}
