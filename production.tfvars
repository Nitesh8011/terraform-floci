# production = its own emulated Floci account (333333333333)
region             = "us-east-1"
account_access_key = "333333333333"

# vpc module
primary_vpc          = "30.40.0.0/16"
private_subnet_cidrs = ["30.40.1.0/24", "30.40.2.0/24"]
public_subnet_cidrs  = ["30.40.3.0/24", "30.40.4.0/24"]
availability_zone    = ["us-east-1a", "us-east-1b"]
