locals {
  dashboard_widgets = [
    {
      type = "metric", x = 0, y = 0, width = 12, height = 6
      properties = {
        title   = "App availability (synthetic probe)"
        region  = var.region
        view    = "timeSeries"
        stat    = "Average"
        period  = 60
        yAxis   = { left = { min = 0, max = 1 } }
        metrics = [[local.probe_namespace, "Availability", "Target", var.app_url]]
      }
    },
    {
      type = "metric", x = 12, y = 0, width = 12, height = 6
      properties = {
        title  = "App latency (ms)"
        region = var.region
        view   = "timeSeries"
        period = 60
        metrics = [
          [local.probe_namespace, "LatencyMs", "Target", var.app_url, { stat = "p50", label = "p50" }],
          ["...", { stat = "p90", label = "p90" }],
        ]
      }
    },
    {
      type = "metric", x = 0, y = 6, width = 8, height = 6
      properties = {
        title  = "ECS running tasks"
        region = var.region
        view   = "timeSeries"
        stat   = "Minimum"
        period = 60
        metrics = [
          ["ECS/ContainerInsights", "RunningTaskCount", "ClusterName", var.ecs_cluster_name, "ServiceName", var.ecs_service_name],
          [".", "DesiredTaskCount", ".", ".", ".", "."],
        ]
      }
    },
    {
      type = "metric", x = 8, y = 6, width = 8, height = 6
      properties = {
        title  = "ECS CPU / memory (%)"
        region = var.region
        view   = "timeSeries"
        stat   = "Average"
        period = 60
        metrics = [
          ["AWS/ECS", "CPUUtilization", "ClusterName", var.ecs_cluster_name, "ServiceName", var.ecs_service_name],
          [".", "MemoryUtilization", ".", ".", ".", "."],
        ]
      }
    },
    {
      type = "metric", x = 16, y = 6, width = 8, height = 6
      properties = {
        title  = "Builds"
        region = var.region
        view   = "timeSeries"
        stat   = "Sum"
        period = 300
        metrics = [
          ["AWS/CodeBuild", "SucceededBuilds", "ProjectName", var.codebuild_project],
          [".", "FailedBuilds", ".", "."],
        ]
      }
    },
    {
      type = "metric", x = 0, y = 12, width = 8, height = 6
      properties = {
        title  = "Devbox CPU / memory (%)"
        region = var.region
        view   = "timeSeries"
        stat   = "Average"
        period = 300
        metrics = [
          ["AWS/EC2", "CPUUtilization", "InstanceId", var.devbox_instance_id],
          ["CWAgent", "mem_used_percent", "InstanceId", var.devbox_instance_id],
        ]
      }
    },
    {
      type = "metric", x = 8, y = 12, width = 8, height = 6
      properties = {
        title   = "Devbox /home used (%)"
        region  = var.region
        view    = "timeSeries"
        stat    = "Maximum"
        period  = 300
        yAxis   = { left = { min = 0, max = 100 } }
        metrics = [["CWAgent", "disk_used_percent", "InstanceId", var.devbox_instance_id, "path", "/home"]]
      }
    },
    {
      type = "metric", x = 16, y = 12, width = 8, height = 6
      properties = {
        title  = "NAT gateway"
        region = var.region
        view   = "timeSeries"
        stat   = "Sum"
        period = 300
        metrics = [
          ["AWS/NATGateway", "BytesOutToDestination", "NatGatewayId", var.nat_gateway_id],
          [".", "ErrorPortAllocation", ".", "."],
          [".", "PacketsDropCount", ".", "."],
        ]
      }
    },
    {
      type = "alarm", x = 0, y = 18, width = 24, height = 4
      properties = {
        title = "Alarms"
        alarms = [
          aws_cloudwatch_metric_alarm.app_unavailable.arn,
          aws_cloudwatch_metric_alarm.app_latency.arn,
          aws_cloudwatch_metric_alarm.ecs_running_tasks.arn,
          aws_cloudwatch_metric_alarm.ecs_cpu.arn,
          aws_cloudwatch_metric_alarm.ecs_memory.arn,
          aws_cloudwatch_metric_alarm.build_failed.arn,
          aws_cloudwatch_metric_alarm.devbox_system_check.arn,
          aws_cloudwatch_metric_alarm.devbox_instance_check.arn,
          aws_cloudwatch_metric_alarm.devbox_home_disk.arn,
          aws_cloudwatch_metric_alarm.nat_port_allocation.arn,
        ]
      }
    },
  ]
}

resource "aws_cloudwatch_dashboard" "this" {
  dashboard_name = var.name
  dashboard_body = jsonencode({ widgets = local.dashboard_widgets })
}
