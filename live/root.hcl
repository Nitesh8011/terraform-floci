remote_state {
  backend = "s3"

  generate = {
    path      = "backend.tf"
    if_exists = "overwrite_terragrunt"
  }

  config = {
    bucket       = "floci-3tier-tf-state-bucket"
    key          = "live/${path_relative_to_include()}/terraform.tfstate"
    region       = "ap-south-1"
    use_lockfile = true

    access_key = "test"
    secret_key = "test"
    endpoints = {
      s3 = local.floci_endpoint
    }

    use_path_style              = true
    skip_credentials_validation = true
    skip_metadata_api_check     = true
    skip_region_validation      = true
    skip_requesting_account_id  = true
  }
}

generate "provider" {
  path      = "provider.tf"
  if_exists = "overwrite_terragrunt"

  contents = <<-EOT
    provider "aws" {
      region                      = "${local.env.region}"
      access_key                  = "${local.env.account_id}"
      secret_key                  = "test"
      skip_credentials_validation = true
      skip_metadata_api_check     = true
      skip_requesting_account_id  = true
      s3_use_path_style           = true

      endpoints {
        s3  = "${local.floci_endpoint}"
        sts = "${local.floci_endpoint}"
        ec2 = "${local.floci_endpoint}"
        kms = "${local.floci_endpoint}"
      }

      default_tags {
        tags = {
          Project     = "3-tier-arch"
          Environment = "${local.env.environment}"
          ManagedBy   = "terragrunt"
        }
      }
    }
  EOT
}

locals {
  floci_endpoint = get_env("FLOCI_ENDPOINT", "http://localhost:4566")

  env = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
}
