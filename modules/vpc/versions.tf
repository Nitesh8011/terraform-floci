# A reusable module states the MINIMUM versions it works with (>=), and leaves
# the exact pin to the root module (provider.tf uses "~> 6.0") and the lock file.
terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.0"
    }
  }
}
