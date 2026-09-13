output "vpc_cidr" {
  value= aws_vpc.primary_vpc.cidr_block
}

output "vpc_arn" {
  value= aws_vpc.primary_vpc.arn
}