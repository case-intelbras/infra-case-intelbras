terraform {
  required_version = ">= 1.10.0, < 2.0.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  backend "s3" {}
}

provider "aws" {
  region = local.controlroom.aws.region
  default_tags {
    tags = local.controlroom.tags
  }
}

variable "runner_public_cidr" {
  description = "Temporary /32 IPv4 egress address of the current GitHub-hosted workflow runner."
  type        = string
  default     = "127.0.0.1/32"

  validation {
    condition     = can(regex("^[0-9]{1,3}(\\.[0-9]{1,3}){3}/32$", var.runner_public_cidr))
    error_message = "runner_public_cidr must be one IPv4 /32 address."
  }
}
