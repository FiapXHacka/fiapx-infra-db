variable "aws_region" {
  description = "AWS region containing the FIAP X VPC and RDS instance"
  type        = string
  default     = "us-east-1"
}

variable "project_name" {
  description = "Project prefix used for AWS resource names and SSM parameters"
  type        = string
  default     = "fiapx"
}

variable "environment" {
  description = "Environment suffix for the application video bucket"
  type        = string
  default     = "dev"
}

variable "video_storage_cors_allowed_origins" {
  description = "Exact browser origins allowed to upload and download video objects"
  type        = list(string)

  validation {
    condition     = length(var.video_storage_cors_allowed_origins) > 0 && alltrue([for origin in var.video_storage_cors_allowed_origins : can(regex("^https?://[^/]+$", origin))])
    error_message = "Provide at least one exact browser origin without a path; wildcard origins are not allowed."
  }
}

variable "video_api_irsa_role_arn" {
  description = "IAM role ARN assumed by the video-api service account through IRSA"
  type        = string

  validation {
    condition     = can(regex("^arn:[^:]+:iam::[0-9]{12}:role/.+$", var.video_api_irsa_role_arn))
    error_message = "video_api_irsa_role_arn must be an IAM role ARN."
  }
}

variable "video_processor_irsa_role_arn" {
  description = "IAM role ARN assumed by the video-processor service account through IRSA"
  type        = string

  validation {
    condition     = can(regex("^arn:[^:]+:iam::[0-9]{12}:role/.+$", var.video_processor_irsa_role_arn))
    error_message = "video_processor_irsa_role_arn must be an IAM role ARN."
  }
}

variable "cluster_name" {
  description = "Name tag of the VPC and name of the EKS cluster"
  type        = string
  default     = "fiapx"
}

variable "db_instance_class" {
  description = "RDS PostgreSQL instance class"
  type        = string
  default     = "db.t4g.micro"
}

variable "postgres_engine_version" {
  description = "Supported PostgreSQL 17 minor version in the selected AWS region"
  type        = string
  default     = "17.12"
}

variable "master_username" {
  description = "RDS administrative username; its password is managed by Secrets Manager"
  type        = string
  default     = "fiapx_master"
}

variable "allocated_storage" {
  description = "Allocated RDS storage in GiB"
  type        = number
  default     = 20
}
