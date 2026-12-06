variable "region" {
  description = "AWS region to deploy this environment's resources in"
  type        = string
}

variable "account_access_key" {
  description = "12-digit access key identifying which emulated Floci account this environment's resources belong to"
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.account_access_key))
    error_message = "account_access_key must be exactly 12 digits (Floci treats this as the account ID)."
  }
}

variable "primary_vpc" {
  type = string
}

variable "private_subnet_cidrs" {
  type = list(string)
}

variable "public_subnet_cidrs" {
  type = list(string)
}

variable "availability_zone" {
  type = list(string)
}

variable "aws_endpoint" {
  description = "Floci endpoint for the AWS provider: localhost on your Mac, host.docker.internal inside CI containers (set TF_VAR_aws_endpoint)"
  type        = string
  default     = "http://localhost:4566"
}
