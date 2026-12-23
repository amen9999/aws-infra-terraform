output "gitea_url" {
  description = "Adresse HTTPS de Gitea"
  value       = "https://${aws_eip.main.public_ip}"
}

output "ec2_public_ip" {
  description = "IP publique fixe de l'instance EC2"
  value       = aws_eip.main.public_ip
}

output "ec2_instance_id" {
  description = "ID de l'instance EC2"
  value       = aws_instance.main.id
}

output "s3_bucket_name" {
  description = "Nom du bucket S3"
  value       = aws_s3_bucket.main.bucket
}

output "rds_endpoint" {
  description = "Endpoint RDS PostgreSQL"
  value       = aws_db_instance.main.endpoint
}

output "cloudwatch_alarm" {
  description = "Nom de l'alarme CloudWatch"
  value       = aws_cloudwatch_metric_alarm.cpu_high.alarm_name
}

output "status_check_alarm" {
  description = "Nom de l'alarme de statut EC2"
  value       = aws_cloudwatch_metric_alarm.status_check_failed.alarm_name
}

output "rds_storage_alarm" {
  description = "Nom de l'alarme stockage RDS"
  value       = aws_cloudwatch_metric_alarm.rds_storage_low.alarm_name
}
