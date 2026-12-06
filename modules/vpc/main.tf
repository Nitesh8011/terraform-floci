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

resource "aws_default_security_group" "default" {
  vpc_id = aws_vpc.primary_vpc.id
}

resource "aws_security_group" "primary_vpc" {
  name        = "allow_tls"
  description = "Allow TLS inbound traffic and all outbound traffic"
  vpc_id      = aws_vpc.primary_vpc.id
  #checkov:skip=CKV2_AWS_5:security groups will be used later

  tags = {
    Name = "allow_tls"
  }
}

resource "aws_vpc_security_group_ingress_rule" "ingress_tls_ipv4" {
  security_group_id = aws_security_group.primary_vpc.id
  description       = "Allow TLS inbound traffic for ipv4"
  cidr_ipv4         = aws_vpc.primary_vpc.cidr_block
  from_port         = 443
  to_port           = 443
  ip_protocol       = "tcp"
}

resource "aws_vpc_security_group_ingress_rule" "ingress_tls_ipv6" {
  security_group_id = aws_security_group.primary_vpc.id
  description       = "Allow TLS inbound traffic for ipv6"
  cidr_ipv6         = aws_vpc.primary_vpc.ipv6_cidr_block
  from_port         = 443
  to_port           = 443
  ip_protocol       = "tcp"
}


resource "aws_flow_log" "primary_vpc" {
  log_destination      = var.flow_log_bucket_arn
  log_destination_type = "s3"
  traffic_type         = "ALL"
  vpc_id               = aws_vpc.primary_vpc.id
  destination_options {
    file_format        = "parquet"
    per_hour_partition = true
  }
}
