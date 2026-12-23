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

variable "db_backup_retention_days" {
  description = "Jours de conservation des sauvegardes RDS (le plan gratuit AWS limite a 1)"
  type        = number
  default     = 1

  validation {
    condition     = var.db_backup_retention_days >= 1 && var.db_backup_retention_days <= 35
    error_message = "La valeur doit etre comprise entre 1 et 35."
  }
}

variable "domain_name" {
  description = "Nom de domaine de Gitea, par exemple mon-nom.duckdns.org (vide : adresse IP)"
  type        = string
  default     = ""

  validation {
    condition     = var.domain_name == "" || can(regex("^[a-z0-9-]+(\\.[a-z0-9-]+)+$", var.domain_name))
    error_message = "Indiquer seulement le nom, en minuscules, sans https:// ni chemin."
  }
}
