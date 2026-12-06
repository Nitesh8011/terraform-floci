# staging = its own emulated Floci account (222222222222)
region             = "us-east-2"
account_access_key = "222222222222"

# vpc module
primary_vpc          = "10.20.0.0/16"
private_subnet_cidrs = ["10.20.1.0/24", "10.20.2.0/24"]
public_subnet_cidrs  = ["10.20.3.0/24", "10.20.4.0/24"]
availability_zone    = ["us-east-2a", "us-east-2b"]
