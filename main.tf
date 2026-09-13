data "aws_caller_identity" "current" {}


module "vpc_module" {
  source = "./modules/vpc"
  cidr   = var.primary_vpc
}