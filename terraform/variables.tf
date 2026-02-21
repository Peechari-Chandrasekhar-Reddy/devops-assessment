variable "region"       { default = "us-east-1" }
variable "account_id"   { default = "380029909250" }
variable "vpc_id"       { default = "vpc-07da99fdd28749a56" }
variable "project"      { default = "devops-assessment" }
variable "instance_type"{ default = "t3.micro" }
variable "key_name"     { default = "platformecr" }
variable "my_ip" {
  description = "Your public IP in CIDR (https://checkip.amazonaws.com)"
  type        = string
}
