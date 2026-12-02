# Black-box check of the app from inside the VPC, once a minute.
# Infrastructure metrics can all look healthy while the app is unreachable
# (bad SG rule, DNS record missing, task crash-looping); this catches that.

data "archive_file" "probe" {
  type        = "zip"
  source_file = "${path.module}/probe/probe.py"
  output_path = "${path.root}/.build/probe.zip"
}

resource "aws_security_group" "probe" {
  name        = "${var.name}-probe"
  description = "Synthetic probe: egress only"
  vpc_id      = var.vpc_id

  tags = { Name = "${var.name}-probe" }
}

resource "aws_vpc_security_group_egress_rule" "probe_all" {
  security_group_id = aws_security_group.probe.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

resource "aws_iam_role" "probe" {
  name = "${var.name}-probe"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

# ENI management + CloudWatch Logs.
resource "aws_iam_role_policy_attachment" "probe_vpc" {
  role       = aws_iam_role.probe.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaVPCAccessExecutionRole"
}

resource "aws_cloudwatch_log_group" "probe" {
  name              = "/aws/lambda/${var.name}-probe"
  retention_in_days = var.log_retention_days
}

resource "aws_lambda_function" "probe" {
  function_name    = "${var.name}-probe"
  description      = "HTTP check of ${var.app_url} from inside the VPC"
  role             = aws_iam_role.probe.arn
  runtime          = "python3.13"
  handler          = "probe.handler"
  filename         = data.archive_file.probe.output_path
  source_code_hash = data.archive_file.probe.output_base64sha256
  timeout          = 15
  memory_size      = 128

  environment {
    variables = {
      TARGET_URL       = var.app_url
      METRIC_NAMESPACE = local.probe_namespace
      TIMEOUT_SECONDS  = "5"
    }
  }

  vpc_config {
    subnet_ids         = var.probe_subnet_ids
    security_group_ids = [aws_security_group.probe.id]
  }

  depends_on = [
    aws_iam_role_policy_attachment.probe_vpc,
    aws_cloudwatch_log_group.probe,
  ]
}

resource "aws_cloudwatch_event_rule" "probe" {
  name                = "${var.name}-probe"
  description         = "Runs the synthetic probe"
  schedule_expression = "rate(1 minute)"
}

resource "aws_cloudwatch_event_target" "probe" {
  rule = aws_cloudwatch_event_rule.probe.name
  arn  = aws_lambda_function.probe.arn
}

resource "aws_lambda_permission" "probe" {
  statement_id  = "AllowEventBridge"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.probe.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.probe.arn
}
