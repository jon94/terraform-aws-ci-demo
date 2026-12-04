variable "aws_region" {
  description = "Target AWS region for EC2 provisioning."
  type        = string
  default     = "ap-southeast-1"
}

variable "instance_type" {
  description = "EC2 instance type to provision."
  type        = string
  default     = "t3.micro"
}

variable "ebs_encrypted" {
  description = "Whether the root EBS volume is encrypted."
  type        = bool
  default     = true
}

variable "vm_name" {
  description = "Name tag prefix for the EC2 instance."
  type        = string
  default     = "enterprise-app-vm"
}

variable "environment" {
  description = "Target environment tag."
  type        = string
  default     = "sandbox"
}

variable "github_run_id" {
  description = "GitHub Actions run ID used to correlate CI runs with AWS resources and CloudTrail."
  type        = string
  default     = "local"
}

variable "extra_tags" {
  description = "Optional additional tags merged onto all provisioned AWS resources."
  type        = map(string)
  default     = {}
}
