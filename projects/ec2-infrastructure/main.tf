terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  backend "s3" {
    key          = "telugu-pickles/ec2-infrastructure.tfstate"
    region       = "ap-south-2"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region              = "ap-south-2"
  allowed_account_ids = ["224729365656"]

  default_tags {
    tags = {
      Project   = "telugu-pickles-ec2"
      ManagedBy = "terraform"
    }
  }
}

data "aws_instance" "app" {
  instance_id = var.instance_id
}

data "aws_subnet" "instance" {
  id = data.aws_instance.app.subnet_id
}

data "aws_vpc" "app" {
  id = data.aws_subnet.instance.vpc_id
}

data "aws_subnet" "alb" {
  for_each = toset(var.alb_subnet_ids)
  id       = each.value
}

data "aws_route53_zone" "domain" {
  zone_id = var.hosted_zone_id
}

resource "aws_security_group" "alb" {
  name_prefix = "telugu-pickles-ec2-alb-"
  description = "Public HTTPS entry for Telugu Pickles"
  vpc_id      = data.aws_vpc.app.id

  ingress {
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 3002
    to_port     = 3002
    protocol    = "tcp"
    cidr_blocks = [data.aws_vpc.app.cidr_block]
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_security_group" "app" {
  name_prefix = "telugu-pickles-ec2-app-"
  description = "Allow the dedicated load balancer to reach the application"
  vpc_id      = data.aws_vpc.app.id

  ingress {
    from_port       = 3002
    to_port         = 3002
    protocol        = "tcp"
    security_groups = [aws_security_group.alb.id]
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_network_interface_sg_attachment" "app" {
  security_group_id    = aws_security_group.app.id
  network_interface_id = data.aws_instance.app.network_interface_id
}

resource "aws_lb" "app" {
  name               = "telugu-pickles-ec2"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb.id]
  subnets            = var.alb_subnet_ids

  lifecycle {
    precondition {
      condition     = length(var.alb_subnet_ids) >= 2 && length(toset([for subnet in data.aws_subnet.alb : subnet.availability_zone])) >= 2 && alltrue([for subnet in data.aws_subnet.alb : subnet.vpc_id == data.aws_vpc.app.id])
      error_message = "Provide at least two subnets in different availability zones in the EC2 instance's VPC. They must be public subnets."
    }
  }
}

resource "aws_lb_target_group" "app" {
  name        = "telugu-pickles-ec2"
  port        = 3002
  protocol    = "HTTP"
  target_type = "instance"
  vpc_id      = data.aws_vpc.app.id

  health_check {
    path                = "/api/health"
    matcher             = "200"
    interval            = 30
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }
}

resource "aws_lb_target_group_attachment" "app" {
  target_group_arn = aws_lb_target_group.app.arn
  target_id        = data.aws_instance.app.id
  port             = 3002
}

resource "aws_acm_certificate" "app" {
  domain_name       = var.domain_name
  validation_method = "DNS"

  lifecycle {
    create_before_destroy = true
    precondition {
      condition     = !data.aws_route53_zone.domain.private_zone && endswith("${trimsuffix(var.domain_name, ".")}.", ".${trimsuffix(data.aws_route53_zone.domain.name, ".")}.")
      error_message = "The domain must be a subdomain of the specified public Route 53 hosted zone."
    }
  }
}

resource "aws_route53_record" "certificate_validation" {
  for_each = {
    for option in aws_acm_certificate.app.domain_validation_options : option.domain_name => option
  }
  zone_id = data.aws_route53_zone.domain.zone_id
  name    = each.value.resource_record_name
  type    = each.value.resource_record_type
  records = [each.value.resource_record_value]
  ttl     = 300
}

resource "aws_acm_certificate_validation" "app" {
  certificate_arn         = aws_acm_certificate.app.arn
  validation_record_fqdns = [for record in aws_route53_record.certificate_validation : record.fqdn]
}

resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.app.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = aws_acm_certificate_validation.app.certificate_arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app.arn
  }
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.app.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = "redirect"
    redirect {
      port        = "443"
      protocol    = "HTTPS"
      status_code = "HTTP_301"
    }
  }
}

resource "aws_route53_record" "app" {
  zone_id = data.aws_route53_zone.domain.zone_id
  name    = var.domain_name
  type    = "A"

  alias {
    name                   = aws_lb.app.dns_name
    zone_id                = aws_lb.app.zone_id
    evaluate_target_health = true
  }
}

output "application_url" {
  value = "https://${var.domain_name}"
}

output "target_group_arn" {
  value = aws_lb_target_group.app.arn
}

output "load_balancer_dns_name" {
  value = aws_lb.app.dns_name
}
