# Same names as the service layer's partner outputs. Your own service root re-emits the first three (contract);
# your xacct root reads the NLB ones from this state. Null while enable_account_b is false.
output "partner_cluster" { value = one(module.partner[*].cluster_name) }
output "partner_service" { value = one(module.partner[*].service_name) }
output "partner_sg_id" { value = one(module.partner[*].task_sg_id) }
output "partner_nlb_arn" { value = one(aws_lb.partner[*].arn) }
output "partner_nlb_dns_name" { value = one(aws_lb.partner[*].dns_name) }
output "partner_nlb_zone_id" { value = one(aws_lb.partner[*].zone_id) }
output "partner_nlb_sg_id" { value = one(aws_security_group.partner_nlb[*].id) }
