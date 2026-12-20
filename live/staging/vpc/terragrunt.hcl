include "root" {
  path   = find_in_parent_folders("root.hcl")
  expose = true
}

terraform {
  source = "../../../modules//vpc"
}

dependency "flow_logs" {
  config_path = "../../central/flow-logs"
}

inputs = {
  cidr                 = include.root.locals.env.primary_vpc
  private_subnet_cidrs = include.root.locals.env.private_subnet_cidrs
  public_subnet_cidrs  = include.root.locals.env.public_subnet_cidrs
  azs                  = include.root.locals.env.azs
  flow_log_bucket_arn  = dependency.flow_logs.outputs.vpc_flow_log_arn
}
