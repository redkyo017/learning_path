# --- Contract outputs. Absent resources are null, never an error. ----------

output "distribution_id" { value = aws_cloudfront_distribution.main.id }
output "distribution_domain" { value = aws_cloudfront_distribution.main.domain_name }
output "web_acl_arn" { value = one(aws_wafv2_web_acl.main[*].arn) }
output "web_acl_name" { value = one(aws_wafv2_web_acl.main[*].name) }
output "web_acl_id" { value = one(aws_wafv2_web_acl.main[*].id) }
output "vpc_origin_id" { value = one(aws_cloudfront_vpc_origin.alb[*].id) }
output "cert_arn_use1" { value = one(aws_acm_certificate_validation.use1[*].certificate_arn) }
output "cert_arn_regional" { value = one(aws_acm_certificate_validation.regional[*].certificate_arn) }
