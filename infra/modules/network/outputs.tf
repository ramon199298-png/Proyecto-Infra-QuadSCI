output "vpc_id" {
  value = aws_vpc.this.id
}

output "vpc_cidr" {
  value = aws_vpc.this.cidr_block
}

output "private_subnet_ids" {
  description = "Subnets with outbound-only internet access (via NAT)."
  value       = aws_subnet.private[*].id
}

output "isolated_subnet_ids" {
  description = "Subnets with no internet route at all."
  value       = aws_subnet.isolated[*].id
}

output "nat_public_ip" {
  value = aws_eip.nat.public_ip
}

output "nat_gateway_id" {
  value = aws_nat_gateway.this.id
}
