# Application Auto Scaling for the app service. desired_count is ignored in the
# service module, so the policies and Terraform do not fight.
#
# cpu_highres creates the HighResolution policy only. Terraform 6.74.0 has no
# argument for 20-second service metrics; the Day 3 CLI step
# (`aws ecs update-service --monitoring ...`) must finish its deployment first.
# Whether apply accepts the HighResolution type is a check (validate accepts any string).

locals {
  scaling_on  = var.scaling_mode != "none"
  resource_id = "service/${local.cluster_name}/${local.service_name}"
}

resource "aws_appautoscaling_target" "app" {
  count              = local.scaling_on ? 1 : 0
  service_namespace  = "ecs"
  scalable_dimension = "ecs:service:DesiredCount"
  resource_id        = local.resource_id
  min_capacity       = var.min_capacity
  max_capacity       = var.max_capacity
  depends_on         = [module.app]
}

resource "aws_appautoscaling_policy" "cpu" {
  count              = var.scaling_mode == "cpu" ? 1 : 0
  name               = "${var.name_prefix}-cpu"
  policy_type        = "TargetTrackingScaling"
  service_namespace  = aws_appautoscaling_target.app[0].service_namespace
  scalable_dimension = aws_appautoscaling_target.app[0].scalable_dimension
  resource_id        = aws_appautoscaling_target.app[0].resource_id

  target_tracking_scaling_policy_configuration {
    target_value       = 50
    scale_out_cooldown = 60
    scale_in_cooldown  = 120
    predefined_metric_specification {
      predefined_metric_type = "ECSServiceAverageCPUUtilization"
    }
  }
}

resource "aws_appautoscaling_policy" "cpu_highres" {
  count              = var.scaling_mode == "cpu_highres" ? 1 : 0
  name               = "${var.name_prefix}-cpu-highres"
  policy_type        = "TargetTrackingScaling"
  service_namespace  = aws_appautoscaling_target.app[0].service_namespace
  scalable_dimension = aws_appautoscaling_target.app[0].scalable_dimension
  resource_id        = aws_appautoscaling_target.app[0].resource_id

  target_tracking_scaling_policy_configuration {
    target_value       = 50
    scale_out_cooldown = 60
    scale_in_cooldown  = 120
    predefined_metric_specification {
      predefined_metric_type = "ECSServiceAverageCPUUtilizationHighResolution"
    }
  }
}

# Request-count tracking is documented as unsupported for blue/green.
resource "aws_appautoscaling_policy" "requests" {
  count              = var.scaling_mode == "requests" ? 1 : 0
  name               = "${var.name_prefix}-requests"
  policy_type        = "TargetTrackingScaling"
  service_namespace  = aws_appautoscaling_target.app[0].service_namespace
  scalable_dimension = aws_appautoscaling_target.app[0].scalable_dimension
  resource_id        = aws_appautoscaling_target.app[0].resource_id

  target_tracking_scaling_policy_configuration {
    target_value       = 100
    scale_out_cooldown = 60
    scale_in_cooldown  = 120
    predefined_metric_specification {
      predefined_metric_type = "ALBRequestCountPerTarget"
      resource_label         = "${aws_lb.main.arn_suffix}/${aws_lb_target_group.blue.arn_suffix}"
    }
  }

  lifecycle {
    precondition {
      condition     = var.deployment_strategy != "BLUE_GREEN"
      error_message = "scaling_mode = requests is not supported with deployment_strategy = BLUE_GREEN (ALBRequestCountPerTarget is documented unsupported for blue/green). Use cpu or step."
    }
  }
}

# Step scaling: we own the alarms. CPU alarms use the service-level metric.
resource "aws_appautoscaling_policy" "step_out" {
  count              = var.scaling_mode == "step" ? 1 : 0
  name               = "${var.name_prefix}-step-out"
  policy_type        = "StepScaling"
  service_namespace  = aws_appautoscaling_target.app[0].service_namespace
  scalable_dimension = aws_appautoscaling_target.app[0].scalable_dimension
  resource_id        = aws_appautoscaling_target.app[0].resource_id

  step_scaling_policy_configuration {
    adjustment_type         = "ChangeInCapacity"
    cooldown                = 60
    metric_aggregation_type = "Average"
    step_adjustment {
      metric_interval_lower_bound = 0
      metric_interval_upper_bound = 20
      scaling_adjustment          = 1
    }
    step_adjustment {
      metric_interval_lower_bound = 20
      scaling_adjustment          = 2
    }
  }
}

resource "aws_appautoscaling_policy" "step_in" {
  count              = var.scaling_mode == "step" ? 1 : 0
  name               = "${var.name_prefix}-step-in"
  policy_type        = "StepScaling"
  service_namespace  = aws_appautoscaling_target.app[0].service_namespace
  scalable_dimension = aws_appautoscaling_target.app[0].scalable_dimension
  resource_id        = aws_appautoscaling_target.app[0].resource_id

  step_scaling_policy_configuration {
    adjustment_type         = "ChangeInCapacity"
    cooldown                = 120
    metric_aggregation_type = "Average"
    step_adjustment {
      metric_interval_upper_bound = 0
      scaling_adjustment          = -1
    }
  }
}

resource "aws_cloudwatch_metric_alarm" "step_high" {
  count               = var.scaling_mode == "step" ? 1 : 0
  alarm_name          = "${var.name_prefix}-cpu-high"
  namespace           = "AWS/ECS"
  metric_name         = "CPUUtilization"
  dimensions          = { ClusterName = local.cluster_name, ServiceName = local.service_name }
  statistic           = "Average"
  period              = 60
  evaluation_periods  = 2
  threshold           = 60
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_appautoscaling_policy.step_out[0].arn]
}

resource "aws_cloudwatch_metric_alarm" "step_low" {
  count               = var.scaling_mode == "step" ? 1 : 0
  alarm_name          = "${var.name_prefix}-cpu-low"
  namespace           = "AWS/ECS"
  metric_name         = "CPUUtilization"
  dimensions          = { ClusterName = local.cluster_name, ServiceName = local.service_name }
  statistic           = "Average"
  period              = 60
  evaluation_periods  = 5
  threshold           = 30
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_appautoscaling_policy.step_in[0].arn]
}
