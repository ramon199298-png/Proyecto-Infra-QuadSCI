output "instance_id" {
  value = aws_instance.this.id
}

output "security_group_id" {
  value = aws_security_group.this.id
}

output "home_volume_id" {
  value = aws_ebs_volume.home.id
}

output "private_ip" {
  value = aws_instance.this.private_ip
}
