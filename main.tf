module "central" {
  source = "./modules/central"
}

module "vpc_module" {
  source               = "./modules/vpc"
  cidr                 = var.primary_vpc
  private_subnet_cidrs = var.private_subnet_cidrs
  public_subnet_cidrs  = var.public_subnet_cidrs
  azs                  = var.availability_zone
  flow_log_bucket_arn  = module.central.vpc_flow_log_arn
}
