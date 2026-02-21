output "alb_dns"         { value = aws_lb.app.dns_name }
output "asg_name"        { value = aws_autoscaling_group.app.name }
output "verify_command"  { value = "./verify_endpoints.sh ${aws_lb.app.dns_name}" }
output "ecr_service_a"   { value = "${var.account_id}.dkr.ecr.${var.region}.amazonaws.com/service-a:v2" }
output "ecr_service_b"   { value = "${var.account_id}.dkr.ecr.${var.region}.amazonaws.com/service-b:v1" }
