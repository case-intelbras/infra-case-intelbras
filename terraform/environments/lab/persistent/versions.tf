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

locals {
  controlroom = yamldecode(file("../../../../controlroom.yaml"))
}

provider "aws" {
  region = local.controlroom.aws.region
  default_tags { tags = local.controlroom.tags }
}
