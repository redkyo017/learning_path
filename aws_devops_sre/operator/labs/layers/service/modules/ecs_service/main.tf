resource "aws_ecs_cluster" "this" {
  name = var.cluster_name
}

resource "aws_cloudwatch_log_group" "app" {
  name              = var.log_group_name
  retention_in_days = 1
}

resource "aws_security_group" "task" {
  name        = var.task_sg_name
  description = "Fargate tasks: container port from the listed sources only"
  vpc_id      = var.vpc_id
  tags        = { Name = var.task_sg_name }
}

resource "aws_vpc_security_group_ingress_rule" "from_sg" {
  count                        = length(var.ingress_sg_ids)
  security_group_id            = aws_security_group.task.id
  ip_protocol                  = "tcp"
  from_port                    = var.container_port
  to_port                      = var.container_port
  referenced_security_group_id = var.ingress_sg_ids[count.index]
}

resource "aws_vpc_security_group_ingress_rule" "probe" {
  count             = length(var.probe_cidrs)
  security_group_id = aws_security_group.task.id
  ip_protocol       = "tcp"
  from_port         = var.container_port
  to_port           = var.container_port
  cidr_ipv4         = var.probe_cidrs[count.index]
  description       = "enable_probe drill"
}

# Tasks need outbound for ECR, logs and DNS (no NAT: public IP path).
resource "aws_vpc_security_group_egress_rule" "all" {
  security_group_id = aws_security_group.task.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_ecs_task_definition" "this" {
  family                   = var.family
  cpu                      = var.cpu
  memory                   = var.memory
  network_mode             = "awsvpc"
  requires_compatibilities = ["FARGATE"]
  execution_role_arn       = var.execution_role_arn
  task_role_arn            = var.task_role_arn

  # Keep the old revision ACTIVE: a new image replaces this resource, and without this the provider deregisters the
  # revision a rollback goes back to. Old revisions therefore stay after destroy (no charge is known for them).
  # https://docs.aws.amazon.com/AmazonECS/latest/APIReference/API_DeregisterTaskDefinition.html
  skip_destroy = true

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "ARM64"
  }

  container_definitions = jsonencode([{
    name        = "app"
    image       = var.image
    essential   = true
    stopTimeout = var.stop_timeout
    portMappings = [{
      containerPort = var.container_port
      hostPort      = var.container_port
      protocol      = "tcp"
    }]
    environment    = [for k in sort(keys(var.env)) : { name = k, value = var.env[k] }]
    mountPoints    = []
    volumesFrom    = []
    systemControls = []
    logConfiguration = {
      logDriver = "awslogs"
      options = {
        awslogs-group         = aws_cloudwatch_log_group.app.name
        awslogs-region        = var.region
        awslogs-stream-prefix = "app"
      }
    }
  }])
}

resource "aws_ecs_service" "this" {
  name            = var.service_name
  cluster         = aws_ecs_cluster.this.id
  task_definition = aws_ecs_task_definition.this.arn
  desired_count   = var.desired_count
  launch_type     = "FARGATE"

  deployment_minimum_healthy_percent = 100
  deployment_maximum_percent         = 200
  health_check_grace_period_seconds  = var.enable_lb ? var.grace : null

  deployment_controller {
    type = "ECS"
  }

  deployment_configuration {
    strategy             = var.strategy
    bake_time_in_minutes = var.strategy == "BLUE_GREEN" ? tostring(var.bake_minutes) : null
  }

  # breaker ON for ROLLING only. The AWS pages disagree on native
  # blue/green (failure-detection page: yes; breaker page and API: rolling
  # only), so BLUE_GREEN relies on the deployment alarms and manual
  # `stop-service-deployment --stop-type ROLLBACK` (a stage may last 24 h).
  deployment_circuit_breaker {
    enable   = var.circuit_breaker && var.strategy == "ROLLING"
    rollback = var.circuit_breaker && var.strategy == "ROLLING"
  }

  dynamic "alarms" {
    for_each = length(var.alarm_names) > 0 ? [1] : []
    content {
      alarm_names = var.alarm_names
      enable      = true
      rollback    = true
    }
  }

  network_configuration {
    subnets          = var.subnet_ids
    security_groups  = [aws_security_group.task.id]
    assign_public_ip = var.assign_public_ip
  }

  dynamic "load_balancer" {
    for_each = var.enable_lb ? [1] : []
    content {
      target_group_arn = var.target_group_arn
      container_name   = "app"
      container_port   = var.container_port

      # Sent for BOTH strategies: the service already carries the production
      # rule while rolling (only test_listener_rule changes on a flip). ROLLING keeps
      # target_group_arn on blue and has no test rule (null). The NLB service
      # (partner) has no rules and sets advanced_config = false.
      dynamic "advanced_configuration" {
        for_each = var.advanced_config ? [1] : []
        content {
          alternate_target_group_arn = var.alternate_target_group_arn
          production_listener_rule   = var.production_rule_arn
          test_listener_rule         = var.test_rule_arn
          role_arn                   = var.infrastructure_role_arn
        }
      }
    }
  }

  # Autoscaling owns the running count after creation.
  lifecycle {
    ignore_changes = [desired_count]
  }
}
