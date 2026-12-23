variable "instance_id" {
  type    = string
  default = "i-0d091274026a5dda4"
}

variable "hosted_zone_id" {
  type    = string
  default = "Z092095834M3W9BNONKEN"
}

variable "domain_name" {
  type    = string
  default = "pickles.myshop.com"
}

variable "alb_subnet_ids" {
  description = "At least two public subnet IDs in different AZs in the instance's VPC"
  type        = list(string)

  validation {
    condition     = length(var.alb_subnet_ids) >= 2 && length(distinct(var.alb_subnet_ids)) == length(var.alb_subnet_ids)
    error_message = "Provide at least two distinct public subnet IDs."
  }
}
