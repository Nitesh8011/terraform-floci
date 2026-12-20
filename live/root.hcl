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
      s3 = "http://localhost:4566"
    }

    use_path_style              = true
    skip_credentials_validation = true
    skip_metadata_api_check     = true
    skip_region_validation      = true
    skip_requesting_account_id  = true
  }
}
