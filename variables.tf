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
