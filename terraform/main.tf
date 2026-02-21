##############################################################################
# terraform/main.tf  —  DevOps Assessment Infrastructure
# Region  : us-east-1
# Account : 380029909250
##############################################################################

terraform {
  required_version = ">= 1.5"
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 5.0" }
  }
}

provider "aws" { region = var.region }

locals {
  ecr  = "${var.account_id}.dkr.ecr.${var.region}.amazonaws.com"
  tags = { Project = var.project, ManagedBy = "Terraform", Env = "assessment" }
}

data "aws_ami" "al2" {
  most_recent = true
  owners      = ["amazon"]
  filter { name = "name",   values = ["amzn2-ami-hvm-*-x86_64-gp2"] }
  filter { name = "state",  values = ["available"] }
}

data "aws_subnets" "all" {
  filter { name = "vpc-id", values = [var.vpc_id] }
}

# ── Security Groups ───────────────────────────────────────────────────────────

resource "aws_security_group" "alb" {
  name        = "${var.project}-alb-sg"
  description = "ALB — HTTP/HTTPS public"
  vpc_id      = var.vpc_id
  tags        = merge(local.tags, { Name = "${var.project}-alb-sg" })

  ingress { from_port = 80;  to_port = 80;  protocol = "tcp"; cidr_blocks = ["0.0.0.0/0"] }
  ingress { from_port = 443; to_port = 443; protocol = "tcp"; cidr_blocks = ["0.0.0.0/0"] }
  egress  { from_port = 0;   to_port = 0;   protocol = "-1";  cidr_blocks = ["0.0.0.0/0"] }
}

resource "aws_security_group" "ec2" {
  name        = "${var.project}-ec2-sg"
  description = "EC2 — SSH from operator; app ports from ALB only"
  vpc_id      = var.vpc_id
  tags        = merge(local.tags, { Name = "${var.project}-ec2-sg" })

  ingress { from_port = 22;   to_port = 22;   protocol = "tcp"; cidr_blocks      = [var.my_ip] }
  ingress { from_port = 5000; to_port = 5000; protocol = "tcp"; security_groups  = [aws_security_group.alb.id] }
  ingress { from_port = 5001; to_port = 5001; protocol = "tcp"; security_groups  = [aws_security_group.alb.id] }
  egress  { from_port = 0;    to_port = 0;    protocol = "-1";  cidr_blocks      = ["0.0.0.0/0"] }
}

# ── IAM ───────────────────────────────────────────────────────────────────────

resource "aws_iam_role" "ec2" {
  name = "${var.project}-ec2-role"
  tags = local.tags
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{ Effect = "Allow", Principal = { Service = "ec2.amazonaws.com" }, Action = "sts:AssumeRole" }]
  })
}

resource "aws_iam_role_policy_attachment" "ecr" {
  role       = aws_iam_role.ec2.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly"
}

resource "aws_iam_instance_profile" "ec2" {
  name = "${var.project}-ec2-profile"
  role = aws_iam_role.ec2.name
  tags = local.tags
}

# ── ALB + Target Groups ───────────────────────────────────────────────────────

resource "aws_lb" "app" {
  name               = "${var.project}-alb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb.id]
  subnets            = data.aws_subnets.all.ids
  tags               = merge(local.tags, { Name = "${var.project}-alb" })
}

resource "aws_lb_target_group" "a" {
  name     = "${var.project}-tg-svc-a"
  port     = 5000; protocol = "HTTP"; vpc_id = var.vpc_id
  tags     = merge(local.tags, { Name = "${var.project}-tg-svc-a" })
  health_check { path = "/health"; matcher = "200"; healthy_threshold = 2; unhealthy_threshold = 3 }
}

resource "aws_lb_target_group" "b" {
  name     = "${var.project}-tg-svc-b"
  port     = 5001; protocol = "HTTP"; vpc_id = var.vpc_id
  tags     = merge(local.tags, { Name = "${var.project}-tg-svc-b" })
  health_check { path = "/health"; matcher = "200"; healthy_threshold = 2; unhealthy_threshold = 3 }
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.app.arn
  port = 80; protocol = "HTTP"
  default_action { type = "forward"; target_group_arn = aws_lb_target_group.a.arn }
}

resource "aws_lb_listener_rule" "svc_b" {
  listener_arn = aws_lb_listener.http.arn; priority = 10
  condition    { path_pattern { values = ["/service-b", "/service-b/*"] } }
  action       { type = "forward"; target_group_arn = aws_lb_target_group.b.arn }
}

# ── Launch Template ───────────────────────────────────────────────────────────

resource "aws_launch_template" "app" {
  name_prefix   = "${var.project}-lt-"
  image_id      = data.aws_ami.al2.id
  instance_type = var.instance_type
  key_name      = var.key_name
  tags          = local.tags

  iam_instance_profile { arn = aws_iam_instance_profile.ec2.arn }
  network_interfaces   { associate_public_ip_address = true; security_groups = [aws_security_group.ec2.id] }

  user_data = base64encode(templatefile("${path.module}/user_data.sh.tpl", {
    ecr_base = local.ecr, region = var.region
  }))

  tag_specifications {
    resource_type = "instance"
    tags = merge(local.tags, { Name = "${var.project}-asg-instance" })
  }
  lifecycle { create_before_destroy = true }
}

# ── Auto Scaling Group ────────────────────────────────────────────────────────

resource "aws_autoscaling_group" "app" {
  name_prefix         = "${var.project}-asg-"
  min_size            = 2; desired_capacity = 2; max_size = 4
  vpc_zone_identifier = data.aws_subnets.all.ids
  target_group_arns   = [aws_lb_target_group.a.arn, aws_lb_target_group.b.arn]

  launch_template { id = aws_launch_template.app.id; version = "$Latest" }

  health_check_type         = "ELB"
  health_check_grace_period = 120

  tag { key = "Name";    value = "${var.project}-asg-instance"; propagate_at_launch = true }
  tag { key = "Project"; value = var.project;                   propagate_at_launch = true }
  lifecycle { create_before_destroy = true }
}

# ── Scaling Policies ──────────────────────────────────────────────────────────

resource "aws_autoscaling_policy" "out" {
  name = "${var.project}-scale-out"; autoscaling_group_name = aws_autoscaling_group.app.name
  adjustment_type = "ChangeInCapacity"; scaling_adjustment = 1; cooldown = 300
}

resource "aws_cloudwatch_metric_alarm" "cpu_high" {
  alarm_name          = "${var.project}-cpu-high"
  alarm_description   = "Scale out: CPU > 40% for 5 minutes"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 5; metric_name = "CPUUtilization"; namespace = "AWS/EC2"
  period = 60; statistic = "Average"; threshold = 40; treat_missing_data = "notBreaching"
  dimensions   = { AutoScalingGroupName = aws_autoscaling_group.app.name }
  alarm_actions = [aws_autoscaling_policy.out.arn]
  tags = local.tags
}

resource "aws_autoscaling_policy" "in" {
  name = "${var.project}-scale-in"; autoscaling_group_name = aws_autoscaling_group.app.name
  adjustment_type = "ChangeInCapacity"; scaling_adjustment = -1; cooldown = 300
}

resource "aws_cloudwatch_metric_alarm" "cpu_low" {
  alarm_name          = "${var.project}-cpu-low"
  alarm_description   = "Scale in: CPU < 20% for 10 minutes"
  comparison_operator = "LessThanThreshold"
  evaluation_periods  = 10; metric_name = "CPUUtilization"; namespace = "AWS/EC2"
  period = 60; statistic = "Average"; threshold = 20; treat_missing_data = "notBreaching"
  dimensions   = { AutoScalingGroupName = aws_autoscaling_group.app.name }
  alarm_actions = [aws_autoscaling_policy.in.arn]
  tags = local.tags
}
