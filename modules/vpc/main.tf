resource "aws_vpc" "primary_vpc" {
  cidr_block = var.cidr
  instance_tenancy = "default"

  tags = {
    project = terraform.workspace
    vpc = "primary"
  }
}

resource "aws_subnet" "private_subnets" {
  count = length(var.private_subnet_cidrs)
  vpc_id = aws_vpc.primary_vpc.id
  cidr_block = element(var.private_subnet_cidrs, count.index)
  availability_zone = element(var.azs, count.index)

  tags = {
    project = terraform.workspace
    vpc = "private-subnet"
    Name = "private subnet ${count.index + 1}"
  }
}


resource "aws_subnet" "public_subnets" {
  count = length(var.public_subnet_cidrs)
  vpc_id = aws_vpc.primary_vpc.id
  cidr_block = element(var.public_subnet_cidrs, count.index)
  availability_zone = element(var.azs, count.index)

  tags = {
    project = terraform.workspace
    vpc = "public-subnet"
    name = "public subnet ${count.index + 1}"
  }
}