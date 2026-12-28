output "db_endpoint" {
  description = "Private RDS PostgreSQL endpoint"
  value       = aws_db_instance.this.address
}

output "video_bucket_name" {
  description = "Private S3 bucket for uploaded videos and processed ZIP results"
  value       = aws_s3_bucket.videos.id
}

output "video_bucket_arn" {
  description = "ARN of the private S3 video bucket"
  value       = aws_s3_bucket.videos.arn
}

output "db_port" {
  description = "RDS PostgreSQL port"
  value       = aws_db_instance.this.port
}

output "master_secret_arn" {
  description = "Secrets Manager ARN containing the RDS-managed master credentials"
  value       = aws_db_instance.this.master_user_secret[0].secret_arn
}

output "database_names" {
  description = "Logical database names keyed by service"
  value = {
    for service, config in local.services :
    service => config.database
  }
}

output "service_secret_arns" {
  description = "Secrets Manager ARNs containing each service's database credentials"
  value = {
    for service, secret in aws_secretsmanager_secret.service :
    service => secret.arn
  }
}

output "ssm_parameter_names" {
  description = "SSM parameter names for non-secret connection metadata"
  value = {
    endpoint = aws_ssm_parameter.endpoint.name
    port     = aws_ssm_parameter.port.name
    databases = {
      for service, parameter in aws_ssm_parameter.database_name :
      service => parameter.name
    }
    service_secret_arns = {
      for service, parameter in aws_ssm_parameter.service_secret_arn :
      service => parameter.name
    }
  }
}
