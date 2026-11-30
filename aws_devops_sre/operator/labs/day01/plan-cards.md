# Day 1 plan-reading cards

These six excerpts are **invented** to show Terraform's plan notation. Names and values are made up. They do not claim that a real provider argument behaves this way:
a real answer always comes from the real plan on your screen.

For each card write three lines: (1) in place or replacement, (2) what stops serving or loses data, (3) the first question you would ask before applying.
Answers are in `SOLUTION.md`. Read them after all six.

Legend printed by Terraform: `+` create, `-` destroy, `~` update in place, `-/+` replace (destroy then create), `+/-` replace (create first).

## Card 1

```text
  # aws_ecs_service.app will be updated in-place
  ~ resource "aws_ecs_service" "app" {
      ~ desired_count = 2 -> 4
        id            = "arn:aws:ecs:ap-southeast-1:111111111111:service/opslab/app"
        name          = "app"
        # (9 unchanged attributes hidden)
    }

Plan: 0 to add, 1 to change, 0 to destroy.
```

## Card 2

```text
  # aws_lb.main must be replaced
-/+ resource "aws_lb" "main" {
      ~ arn        = "arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:loadbalancer/app/opslab/abc" -> (known after apply)
      ~ dns_name   = "opslab-123.ap-southeast-1.elb.amazonaws.com" -> (known after apply)
      ~ internal   = false -> true # forces replacement
        name       = "opslab"
    }

  # aws_lb_listener.http must be replaced
-/+ resource "aws_lb_listener" "http" {
      ~ load_balancer_arn = "arn:aws:elasticloadbalancing:...:loadbalancer/app/opslab/abc" -> (known after apply) # forces replacement
    }

Plan: 2 to add, 0 to change, 2 to destroy.
```

## Card 3

```text
  # aws_security_group.task must be replaced
+/- resource "aws_security_group" "task" {
      ~ id          = "sg-0abc" -> (known after apply)
      ~ name        = "opslab-task" -> "opslab-task-v2" # forces replacement
    }

Plan: 1 to add, 0 to change, 1 to destroy.
```

(Hint for yourself: compare the symbol order with Card 2.)

## Card 4

```text
Note: Objects have changed outside of Terraform

Terraform detected the following changes made outside of Terraform since the last "terraform apply":

  # aws_security_group.web has changed
  ~ resource "aws_security_group" "web" {
        id      = "sg-0abc"
      ~ ingress = [
          + {
              + cidr_blocks = [
                  + "0.0.0.0/0",
                ]
              + from_port   = 22
              + to_port     = 22
              + protocol    = "tcp"
            },
            # (1 unchanged element hidden)
        ]
    }

  # aws_security_group.web will be updated in-place
  ~ resource "aws_security_group" "web" {
        id      = "sg-0abc"
      ~ ingress = [
          - {
              - cidr_blocks = [
                  - "0.0.0.0/0",
                ]
              - from_port   = 22
              - to_port     = 22
              - protocol    = "tcp"
            },
            # (1 unchanged element hidden)
        ]
    }

Plan: 0 to add, 1 to change, 0 to destroy.
```

## Card 5

```text
  # aws_s3_bucket.logs[0] will be destroyed
  # (because index [0] is out of range for count)
  - resource "aws_s3_bucket" "logs" {
      - bucket = "opslab-logs-111111111111" -> null
    }

Plan: 0 to add, 0 to change, 1 to destroy.
```

## Card 6

```text
  # aws_iam_role.imported will be updated in-place
  # (imported from "opslab-d1-imported")
  ~ resource "aws_iam_role" "imported" {
        id   = "opslab-d1-imported"
      ~ tags = {
          - "Owner" = "alice" -> null
        }
        # (11 unchanged attributes hidden)
    }

Plan: 1 to import, 0 to add, 1 to change, 0 to destroy.
```
