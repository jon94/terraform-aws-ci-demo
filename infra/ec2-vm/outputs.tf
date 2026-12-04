output "instance_id" {
  description = "Provisioned EC2 instance ID."
  value       = aws_instance.app_vm.id
}

output "instance_type" {
  description = "Provisioned EC2 instance type."
  value       = aws_instance.app_vm.instance_type
}

output "region" {
  description = "AWS region where the EC2 instance was provisioned."
  value       = var.aws_region
}
