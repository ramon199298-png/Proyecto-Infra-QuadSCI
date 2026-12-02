data "aws_subnet" "this" {
  id = var.subnet_id
}

# AL2023 ships with the SSM agent and AWS CLI v2.
data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

# --- IAM --------------------------------------------------------------------------

resource "aws_iam_role" "this" {
  name = "${var.name}-devbox"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "ssm_core" {
  role       = aws_iam_role.this.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# Lets the CloudWatch agent publish memory and /home disk metrics.
resource "aws_iam_role_policy_attachment" "cloudwatch_agent" {
  role       = aws_iam_role.this.name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchAgentServerPolicy"
}

resource "aws_iam_instance_profile" "this" {
  name = "${var.name}-devbox"
  role = aws_iam_role.this.name
}

# --- Security group ------------------------------------------------------------
# No ingress: Session Manager connections are opened outbound by the agent.

resource "aws_security_group" "this" {
  name        = "${var.name}-devbox"
  description = "Dev environment: no ingress, egress only"
  vpc_id      = var.vpc_id

  tags = { Name = "${var.name}-devbox" }
}

resource "aws_vpc_security_group_egress_rule" "all" {
  security_group_id = aws_security_group.this.id
  description       = "Outbound (VPC endpoints, app, internet via NAT)"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

# --- /home volume ---------------------------------------------------------------
# Separate from the instance so it survives stop/start and instance replacement.

resource "aws_ebs_volume" "home" {
  availability_zone = data.aws_subnet.this.availability_zone
  size              = var.home_volume_size
  type              = "gp3"
  encrypted         = true

  tags = { Name = "${var.name}-devbox-home" }
}

resource "aws_instance" "this" {
  ami                         = data.aws_ssm_parameter.al2023.value
  instance_type               = var.instance_type
  subnet_id                   = var.subnet_id
  vpc_security_group_ids      = [aws_security_group.this.id]
  iam_instance_profile        = aws_iam_instance_profile.this.name
  associate_public_ip_address = false

  metadata_options {
    http_tokens   = "required"
    http_endpoint = "enabled"
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = 20
    encrypted   = true
  }

  user_data = templatefile("${path.module}/user_data.sh.tftpl", {
    home_volume_id   = aws_ebs_volume.home.id
    code_server_port = var.code_server_port
    app_url          = var.app_url
  })
  user_data_replace_on_change = true

  tags = { Name = "${var.name}-devbox" }

  lifecycle {
    # New AMIs shouldn't replace a running devbox.
    ignore_changes = [ami]
  }
}

resource "aws_volume_attachment" "home" {
  device_name                    = "/dev/sdf"
  volume_id                      = aws_ebs_volume.home.id
  instance_id                    = aws_instance.this.id
  stop_instance_before_detaching = true
}
