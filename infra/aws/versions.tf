terraform {
  required_version = ">= 1.10.0, < 2.0.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # Once the state bucket from this module exists, move this module's own
  # state into it with an s3 backend block like the one in README.md
  # ("Using the state bucket"). The first apply has to use local state,
  # because the bucket does not exist yet.
}

provider "aws" {
  region = var.region

  default_tags {
    tags = var.tags
  }
}
