variable "aws_region" {
  description = "AWS region"
  type        = string
  default     = "eu-west-3"
}

variable "project_name" {
  description = "Nom du projet"
  type        = string
  default     = "aws-infra-stage"
}

variable "db_password" {
  description = "Mot de passe RDS"
  type        = string
  sensitive   = true
}

# Marquees sensibles : le plan est publie en commentaire dans les pull requests
variable "admin_cidr" {
  description = "IP autorisee a acceder a Gitea (format x.x.x.x/32)"
  type        = string
  sensitive   = true
}

variable "alert_email" {
  description = "Email recevant les alertes CloudWatch"
  type        = string
  sensitive   = true
}