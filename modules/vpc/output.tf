output "vpc_cidr" {
  value = aws_vpc.primary_vpc.cidr_block
}

output "vpc_arn" {
  value = aws_vpc.primary_vpc.arn
}

output "public_subnet_cidrs" {
  value = aws_subnet.public_subnets[*].cidr_block
}

output "private_subnet_cidrs" {
  value = aws_subnet.private_subnets[*].cidr_block
}

output "private_availability_zone" {
  value = aws_subnet.private_subnets[*].availability_zone
}

output "public_availability_zone" {
  value = aws_subnet.public_subnets[*].availability_zone
}
