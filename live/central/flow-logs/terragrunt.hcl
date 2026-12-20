include "root" {
  path   = find_in_parent_folders("root.hcl")
  expose = true
}

terraform {
  source = "../../../modules//central"
}

inputs = {
  aws_central_account_id = include.root.locals.env.account_id
  aws_central_region     = include.root.locals.env.region
}
