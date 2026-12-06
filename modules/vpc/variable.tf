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
