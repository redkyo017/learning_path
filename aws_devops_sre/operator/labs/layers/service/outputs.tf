# --- Contract outputs. Absent resources are null, never an error. ----------

output "alb_arn" { value = aws_lb.main.arn }
output "alb_dns_name" { value = aws_lb.main.dns_name }
output "alb_sg_id" { value = aws_security_group.alb.id }
output "listener_arn" { value = aws_lb_listener.main.arn }
output "prod_rule_arn" { value = aws_lb_listener_rule.prod.arn }
output "test_rule_arn" { value = one(aws_lb_listener_rule.test[*].arn) }
output "tg_blue_arn" { value = aws_lb_target_group.blue.arn }
output "tg_green_arn" { value = aws_lb_target_group.green.arn }
output "cluster_name" { value = module.app.cluster_name }
output "service_name" { value = module.app.service_name }
output "task_family" { value = module.app.task_family }
output "task_sg_id" { value = module.app.task_sg_id }
output "app_log_group" { value = module.app.log_group }
output "alb_logs_bucket" { value = aws_s3_bucket.logs.id }
output "scalable_resource_id" { value = one(aws_appautoscaling_target.app[*].resource_id) }
output "partner_cluster" { value = one(module.partner[*].cluster_name) }
output "partner_service" { value = one(module.partner[*].service_name) }
output "partner_sg_id" { value = one(module.partner[*].task_sg_id) }

# --- Extra (not contract): partner NLB, for xacct. Null while B is off. -----
output "partner_nlb_arn" { value = one(aws_lb.partner[*].arn) }
output "partner_nlb_dns_name" { value = one(aws_lb.partner[*].dns_name) }
output "partner_nlb_zone_id" { value = one(aws_lb.partner[*].zone_id) }
output "partner_nlb_sg_id" { value = one(aws_security_group.partner_nlb[*].id) }
