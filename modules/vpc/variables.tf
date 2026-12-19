variable "cidr" {
  type        = string
  description = "Primary VPC CIDR"
}

variable "private_subnet_cidrs" {
  type        = list(string)
  description = "Private Subnet CIDR"
}

variable "public_subnet_cidrs" {
  type        = list(string)
  description = "Public Subnet CIDR"
}

variable "azs" {
  type        = list(string)
  description = "Avability zone of subnets"
}

variable "flow_log_bucket_arn" {
  type        = string
  description = "ARN of the S3 bucket that receives this VPC's flow logs (created outside this module)"
}
