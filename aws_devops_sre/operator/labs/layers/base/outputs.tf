# --- Contract outputs (scripts and later layers use only these) ------------
# Anything in account B is null while enable_account_b is false.

output "vpc_a_id" { value = aws_vpc.a.id }
output "vpc_a_cidr" { value = aws_vpc.a.cidr_block }
output "public_subnet_ids" { value = aws_subnet.public_a[*].id }
output "private_subnet_ids" { value = aws_subnet.private_a[*].id }
output "rt_public_a_id" { value = aws_route_table.public_a.id }
output "rt_private_a_ids" { value = aws_route_table.private_a[*].id }
output "ecr_repo_url" { value = aws_ecr_repository.app.repository_url }
output "diag_role_arn_a" { value = aws_iam_role.diag_a.arn }

output "vpc_b_id" { value = one(aws_vpc.b[*].id) }
output "vpc_b_cidr" { value = one(aws_vpc.b[*].cidr_block) }
output "subnets_b" { value = var.enable_account_b ? aws_subnet.b[*].id : null }
output "rt_b_id" { value = one(aws_route_table.b[*].id) }
output "vpc_overlap_id" { value = one(aws_vpc.overlap[*].id) }
output "subnets_overlap" { value = var.enable_account_b ? aws_subnet.overlap[*].id : null }
output "diag_role_arn_b" { value = one(aws_iam_role.diag_b[*].arn) }

# --- Extra outputs for the service layer (not part of the contract) --------

output "ecs_execution_role_arn_a" { value = aws_iam_role.ecs_execution_a.arn }
output "ecs_task_role_arn_a" { value = aws_iam_role.ecs_task_a.arn }
output "ecs_infrastructure_role_arn_a" { value = aws_iam_role.ecs_infrastructure_a.arn }
output "ecs_execution_role_arn_b" { value = one(aws_iam_role.ecs_execution_b[*].arn) }
output "ecs_task_role_arn_b" { value = one(aws_iam_role.ecs_task_b[*].arn) }
output "vpc_overlap_cidr" { value = one(aws_vpc.overlap[*].cidr_block) }
output "rt_overlap_id" { value = one(aws_route_table.overlap[*].id) }
