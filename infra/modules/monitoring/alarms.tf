locals {
  probe_namespace = "QuadSci/Probe"
  alarm_actions   = [aws_sns_topic.alerts.arn]
}

# --- App: user-facing signals first ------------------------------------------------

# Two consecutive failed probes = page. One blip (a deploy swapping the task,
# a slow DNS answer) doesn't. Missing data means the probe itself isn't running,
# which is treated as failing: an alarm that goes quiet when its check dies is
# worse than no alarm.
resource "aws_cloudwatch_metric_alarm" "app_unavailable" {
  alarm_name          = "${var.name}-app-unavailable"
  alarm_description   = "Synthetic probe can't get a 200 from ${var.app_url} inside the VPC."
  namespace           = local.probe_namespace
  metric_name         = "Availability"
  dimensions          = { Target = var.app_url }
  statistic           = "Minimum"
  period              = 60
  evaluation_periods  = 3
  datapoints_to_alarm = 2
  comparison_operator = "LessThanThreshold"
  threshold           = 1
  treat_missing_data  = "breaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.alarm_actions
}

resource "aws_cloudwatch_metric_alarm" "app_latency" {
  alarm_name          = "${var.name}-app-latency-p90"
  alarm_description   = "p90 probe latency above ${var.latency_threshold_ms} ms for 5 minutes."
  namespace           = local.probe_namespace
  metric_name         = "LatencyMs"
  dimensions          = { Target = var.app_url }
  extended_statistic  = "p90"
  period              = 60
  evaluation_periods  = 5
  comparison_operator = "GreaterThanThreshold"
  threshold           = var.latency_threshold_ms
  treat_missing_data  = "notBreaching" # availability alarm already covers "no data"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.alarm_actions
}

# --- App: capacity / saturation ---------------------------------------------------

resource "aws_cloudwatch_metric_alarm" "ecs_running_tasks" {
  alarm_name          = "${var.name}-ecs-running-tasks"
  alarm_description   = "Fewer running tasks than desired (${var.desired_count}) for 3 minutes."
  namespace           = "ECS/ContainerInsights"
  metric_name         = "RunningTaskCount"
  dimensions          = { ClusterName = var.ecs_cluster_name, ServiceName = var.ecs_service_name }
  statistic           = "Minimum"
  period              = 60
  evaluation_periods  = 3
  comparison_operator = "LessThanThreshold"
  threshold           = var.desired_count
  treat_missing_data  = "breaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.alarm_actions
}

resource "aws_cloudwatch_metric_alarm" "ecs_cpu" {
  alarm_name          = "${var.name}-ecs-cpu-high"
  alarm_description   = "Service CPU above 80% for 10 minutes."
  namespace           = "AWS/ECS"
  metric_name         = "CPUUtilization"
  dimensions          = { ClusterName = var.ecs_cluster_name, ServiceName = var.ecs_service_name }
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 2
  comparison_operator = "GreaterThanThreshold"
  threshold           = 80
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.alarm_actions
}

resource "aws_cloudwatch_metric_alarm" "ecs_memory" {
  alarm_name          = "${var.name}-ecs-memory-high"
  alarm_description   = "Service memory above 80% for 10 minutes."
  namespace           = "AWS/ECS"
  metric_name         = "MemoryUtilization"
  dimensions          = { ClusterName = var.ecs_cluster_name, ServiceName = var.ecs_service_name }
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 2
  comparison_operator = "GreaterThanThreshold"
  threshold           = 80
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.alarm_actions
}

# --- Build pipeline -------------------------------------------------------------------

resource "aws_cloudwatch_metric_alarm" "build_failed" {
  alarm_name          = "${var.name}-build-failed"
  alarm_description   = "CodeBuild project ${var.codebuild_project} had a failed build."
  namespace           = "AWS/CodeBuild"
  metric_name         = "FailedBuilds"
  dimensions          = { ProjectName = var.codebuild_project }
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = 1
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_actions
}

# --- Dev environment ----------------------------------------------------------------

# Hardware/hypervisor failure: EC2 moves the instance to healthy hardware.
# The /home volume is EBS, so nothing is lost.
resource "aws_cloudwatch_metric_alarm" "devbox_system_check" {
  alarm_name          = "${var.name}-devbox-system-check"
  alarm_description   = "Devbox failed the EC2 system status check; auto-recover triggered."
  namespace           = "AWS/EC2"
  metric_name         = "StatusCheckFailed_System"
  dimensions          = { InstanceId = var.devbox_instance_id }
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 2
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = 1
  alarm_actions       = concat(local.alarm_actions, ["arn:aws:automate:${var.region}:ec2:recover"])
  ok_actions          = local.alarm_actions
}

# OS-level failure (kernel panic, out of memory). Recover doesn't help here; a
# human looks at it, reboot is one SSM command away.
resource "aws_cloudwatch_metric_alarm" "devbox_instance_check" {
  alarm_name          = "${var.name}-devbox-instance-check"
  alarm_description   = "Devbox failed the EC2 instance status check."
  namespace           = "AWS/EC2"
  metric_name         = "StatusCheckFailed_Instance"
  dimensions          = { InstanceId = var.devbox_instance_id }
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 3
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = 1
  alarm_actions       = local.alarm_actions
  ok_actions          = local.alarm_actions
}

# Published by the CloudWatch agent installed by the devbox user_data.
resource "aws_cloudwatch_metric_alarm" "devbox_home_disk" {
  alarm_name          = "${var.name}-devbox-home-disk"
  alarm_description   = "/home on the devbox is over 85% full."
  namespace           = "CWAgent"
  metric_name         = "disk_used_percent"
  dimensions          = { InstanceId = var.devbox_instance_id, path = "/home" }
  statistic           = "Maximum"
  period              = 300
  evaluation_periods  = 1
  comparison_operator = "GreaterThanThreshold"
  threshold           = 85
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.alarm_actions
}

# --- Network --------------------------------------------------------------------------

# Port exhaustion on the NAT shows up as random outbound timeouts on the devbox
# and failed builds; this metric is the only direct signal for it.
resource "aws_cloudwatch_metric_alarm" "nat_port_allocation" {
  alarm_name          = "${var.name}-nat-port-allocation-errors"
  alarm_description   = "NAT gateway couldn't allocate a source port."
  namespace           = "AWS/NATGateway"
  metric_name         = "ErrorPortAllocation"
  dimensions          = { NatGatewayId = var.nat_gateway_id }
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  comparison_operator = "GreaterThanThreshold"
  threshold           = 0
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.alarm_actions
}
