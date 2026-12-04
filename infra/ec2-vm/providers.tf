terraform {
  required_version = ">= 1.6.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = merge(
      {
        ManagedBy   = "terraform"
        Repository  = "jon94/terraform-aws-ci-demo"
        Environment = var.environment
        GitHubRunId = var.github_run_id
      },
      var.extra_tags,
    )
  }
}
