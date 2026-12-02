output "state_bucket" {
  description = "Put this value in infra/backend.hcl as `bucket`."
  value       = aws_s3_bucket.state.bucket
}

output "backend_hcl" {
  description = "Ready-to-paste content for infra/backend.hcl."
  value       = <<-EOT
    bucket = "${aws_s3_bucket.state.bucket}"
    region = "${var.region}"
  EOT
}
