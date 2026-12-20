locals {
  environment          = "staging"
  account_id           = "111111111111"
  region               = "ap-southeast-1"
  primary_vpc          = "10.10.0.0/16"
  private_subnet_cidrs = ["10.10.1.0/24", "10.10.2.0/24"]
  public_subnet_cidrs  = ["10.10.3.0/24", "10.10.4.0/24"]
  azs                  = ["ap-southeast-1a", "ap-southeast-1b"]
}
