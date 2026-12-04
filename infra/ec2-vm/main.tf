data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2023*-x86_64"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }

  filter {
    name   = "architecture"
    values = ["x86_64"]
  }
}

data "aws_vpcs" "default" {
  filter {
    name   = "isDefault"
    values = ["true"]
  }
}

data "aws_subnets" "default" {
  count = length(data.aws_vpcs.default.ids) > 0 ? 1 : 0

  filter {
    name   = "vpc-id"
    values = [data.aws_vpcs.default.ids[0]]
  }
}

resource "aws_instance" "app_vm" {
  ami           = data.aws_ami.al2023.id
  instance_type = var.instance_type
  subnet_id     = length(data.aws_subnets.default) > 0 && length(data.aws_subnets.default[0].ids) > 0 ? data.aws_subnets.default[0].ids[0] : null

  root_block_device {
    encrypted   = var.ebs_encrypted
    volume_type = "gp3"
    volume_size = 8
  }

  metadata_options {
    http_endpoint = "enabled"
    http_tokens   = "required"
  }

  tags = {
    Name = "${var.vm_name}-${var.github_run_id}"
  }
}
