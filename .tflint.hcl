# TFLint configuration (docs: https://github.com/terraform-linters/tflint/tree/master/docs/user-guide)
#
# Used by the pipeline (checks job) and by .github/scripts/pr.sh.
# Run locally (brew install tflint):
#   tflint --init --recursive --config "$(pwd)/.tflint.hcl"   # download plugins (once per version)
#   tflint --recursive --config "$(pwd)/.tflint.hcl"          # lint every folder
#
# --config needs an absolute path: --recursive enters each folder (like --chdir),
# and a relative path would make TFLint look for a .tflint.hcl inside each folder.

config {
  # When linting the root, also look inside local modules (./modules/...).
  call_module_type = "local"
}

# Terraform language rules: unused declarations, missing version pins,
# deprecated syntax, ... "recommended" is the default rule set.
# (Try preset = "all" to also require descriptions, naming conventions, etc.)
plugin "terraform" {
  enabled = true
  version = "0.17.0"
  source  = "github.com/terraform-linters/tflint-ruleset-terraform"
  preset  = "recommended"
}

# AWS rules: invalid instance types, DB classes, regions, deprecated settings, ...
# deep_check (calling AWS APIs to verify AMIs, IAM profiles, ...) stays off:
# it needs real AWS credentials, not Floci.
plugin "aws" {
  enabled = true
  version = "0.50.0"
  source  = "github.com/terraform-linters/tflint-ruleset-aws"
}
