# Alarms are 60 s periods with treat_missing_data = notBreaching: an idle lab
# has no datapoints, and "no data" must not read as an outage.
# Dimensions: LoadBalancer = aws_lb.arn_suffix ("app/<name>/<id>"),
# TargetGroup = aws_lb_target_group.arn_suffix ("targetgroup/<name>/<id>").
# ELB 5xx (HTTPCode_ELB_5XX_Count) = errors the ALB generated (502/503/504);
# Target 5xx = errors the app returned. Latency is p95 via extended_statistic
# (exclusive with statistic); TargetResponseTime counts target time only.

resource "aws_cloudwatch_metric_alarm" "elb_5xx" {
  alarm_name          = "${var.name_prefix}-elb-5xx"
  namespace           = "AWS/ApplicationELB"
  metric_name         = "HTTPCode_ELB_5XX_Count"
  dimensions          = { LoadBalancer = aws_lb.main.arn_suffix }
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 2
  threshold           = 5
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
}

# Deployment alarm: fails and rolls back a deployment. LoadBalancer-only
# dimension covers both target groups, which blue/green needs.
resource "aws_cloudwatch_metric_alarm" "target_5xx" {
  alarm_name          = "${var.name_prefix}-target-5xx"
  namespace           = "AWS/ApplicationELB"
  metric_name         = "HTTPCode_Target_5XX_Count"
  dimensions          = { LoadBalancer = aws_lb.main.arn_suffix }
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 2
  threshold           = 10
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
}

# Deployment alarm. If it is already in ALARM when a deployment starts, ECS
# ignores the alarm configuration for that deployment (research brief 03): wait for OK.
resource "aws_cloudwatch_metric_alarm" "p95_latency" {
  alarm_name          = "${var.name_prefix}-p95-latency"
  namespace           = "AWS/ApplicationELB"
  metric_name         = "TargetResponseTime"
  dimensions          = { LoadBalancer = aws_lb.main.arn_suffix }
  extended_statistic  = "p95"
  period              = 60
  evaluation_periods  = 2
  threshold           = 2
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
}

# UnHealthyHostCount needs the TargetGroup dimension, so one alarm per group.
# Not a deployment alarm: green is unhealthy by design while it scales up.
resource "aws_cloudwatch_metric_alarm" "unhealthy" {
  for_each = {
    blue  = aws_lb_target_group.blue.arn_suffix
    green = aws_lb_target_group.green.arn_suffix
  }
  alarm_name          = "${var.name_prefix}-unhealthy-${each.key}"
  namespace           = "AWS/ApplicationELB"
  metric_name         = "UnHealthyHostCount"
  dimensions          = { LoadBalancer = aws_lb.main.arn_suffix, TargetGroup = each.value }
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 2
  threshold           = 0
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
}
