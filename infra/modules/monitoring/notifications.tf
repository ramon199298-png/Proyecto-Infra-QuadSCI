data "aws_caller_identity" "current" {}

# CloudWatch and EventBridge can't publish to a topic encrypted with the
# AWS-managed SNS key, so the topic gets its own CMK.
resource "aws_kms_key" "alerts" {
  description         = "${var.name} alerts topic"
  enable_key_rotation = true

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AccountAdmin"
        Effect    = "Allow"
        Principal = { AWS = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:root" }
        Action    = "kms:*"
        Resource  = "*"
      },
      {
        Sid    = "AlarmPublishers"
        Effect = "Allow"
        Principal = {
          Service = ["cloudwatch.amazonaws.com", "events.amazonaws.com"]
        }
        Action   = ["kms:Decrypt", "kms:GenerateDataKey*"]
        Resource = "*"
      },
    ]
  })
}

resource "aws_kms_alias" "alerts" {
  name          = "alias/${var.name}-alerts"
  target_key_id = aws_kms_key.alerts.key_id
}

resource "aws_sns_topic" "alerts" {
  name              = "${var.name}-alerts"
  kms_master_key_id = aws_kms_key.alerts.arn
}

resource "aws_sns_topic_policy" "alerts" {
  arn = aws_sns_topic.alerts.arn
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "CloudWatchAlarms"
        Effect    = "Allow"
        Principal = { Service = "cloudwatch.amazonaws.com" }
        Action    = "sns:Publish"
        Resource  = aws_sns_topic.alerts.arn
        Condition = { StringEquals = { "aws:SourceAccount" = data.aws_caller_identity.current.account_id } }
      },
      {
        Sid       = "EventBridgeRules"
        Effect    = "Allow"
        Principal = { Service = "events.amazonaws.com" }
        Action    = "sns:Publish"
        Resource  = aws_sns_topic.alerts.arn
        Condition = { StringEquals = { "aws:SourceAccount" = data.aws_caller_identity.current.account_id } }
      },
    ]
  })
}

# Email needs a one-time confirmation click from the recipient (AWS requirement).
resource "aws_sns_topic_subscription" "email" {
  for_each = toset(var.alert_emails)

  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = each.value
}

# ECS deployment failures and stopped essential containers. These are events,
# not metrics, so they go straight from EventBridge to the topic.
resource "aws_cloudwatch_event_rule" "ecs_failures" {
  name        = "${var.name}-ecs-failures"
  description = "Failed ECS deployments and tasks stopped by an essential container exit"

  event_pattern = jsonencode({
    source = ["aws.ecs"]
    "$or" = [
      {
        "detail-type" = ["ECS Deployment State Change"]
        detail        = { eventName = ["SERVICE_DEPLOYMENT_FAILED"] }
      },
      {
        "detail-type" = ["ECS Task State Change"]
        detail = {
          clusterArn    = [var.ecs_cluster_arn]
          lastStatus    = ["STOPPED"]
          stoppedReason = [{ prefix = "Essential container" }]
        }
      },
    ]
  })
}

resource "aws_cloudwatch_event_target" "ecs_failures" {
  rule = aws_cloudwatch_event_rule.ecs_failures.name
  arn  = aws_sns_topic.alerts.arn
}
