resource "aws_vpc" "primary_vpc" {
  cidr_block       = var.cidr
  instance_tenancy = "default"

  tags = {
    vpc = "primary"
  }
}

resource "aws_subnet" "private_subnets" {
  count             = length(var.private_subnet_cidrs)
  vpc_id            = aws_vpc.primary_vpc.id
  cidr_block        = element(var.private_subnet_cidrs, count.index)
  availability_zone = element(var.azs, count.index)

  tags = {
    subnet = "private-subnet"
    Name   = "private subnet ${count.index + 1}"
  }
}


resource "aws_subnet" "public_subnets" {
  count             = length(var.public_subnet_cidrs)
  vpc_id            = aws_vpc.primary_vpc.id
  cidr_block        = element(var.public_subnet_cidrs, count.index)
  availability_zone = element(var.azs, count.index)

  tags = {
    subnet = "public-subnet"
    Name   = "public subnet ${count.index + 1}"
  }
}

resource "aws_nat_gateway" "primary_nat_gateway" {
  vpc_id            = aws_vpc.primary_vpc.id
  availability_mode = "regional"
}
