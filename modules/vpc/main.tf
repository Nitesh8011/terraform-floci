resource "aws_vpc" "primary_vpc" {
  cidr_block = var.cidr
  instance_tenancy = "default"

  tags = {
    project = terraform.workspace
  }
}