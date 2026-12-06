terraform {
  # 1.10+ for use_lockfile (S3 native state locking); below 2.0 to avoid surprise breaking changes
  required_version = ">= 1.10, < 2.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  backend "s3" {
    bucket = "floci-3tier-tf-state-bucket"
    key    = "terraform.tfstate"
    # must match the bucket's real region (it was created in ap-south-1)
    region = "ap-south-1"
    endpoints = {
      s3 = "http://localhost:4566"
    }
    use_lockfile = true

    access_key                  = "test"
    secret_key                  = "test"
    skip_credentials_validation = true
    skip_metadata_api_check     = true
    skip_region_validation      = true
    skip_requesting_account_id  = true
    use_path_style              = true
  }
}

provider "aws" {
  region                      = var.region
  access_key                  = var.account_access_key
  secret_key                  = "test"
  skip_credentials_validation = true
  skip_metadata_api_check     = true
  skip_requesting_account_id  = true

  endpoints {
    s3          = var.aws_endpoint
    sts         = var.aws_endpoint
    ec2         = var.aws_endpoint
    elb         = var.aws_endpoint
    autoscaling = var.aws_endpoint
    rds         = var.aws_endpoint
  }

  default_tags {
    tags = {
      Project     = "3-tier-arch"
      Environment = terraform.workspace
      ManagedBy   = "terraform"
    }
  }
}
