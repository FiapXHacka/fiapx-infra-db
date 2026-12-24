data "aws_vpc" "eks" {
  tags = {
    Name = var.cluster_name
  }
}

data "aws_subnets" "private" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.eks.id]
  }

  tags = {
    "kubernetes.io/role/internal-elb" = "1"
  }
}

data "aws_security_groups" "eks_nodes" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.eks.id]
  }

  filter {
    name   = "tag:Name"
    values = ["${var.cluster_name}-node"]
  }
}

data "aws_caller_identity" "current" {}

locals {
  common_tags = {
    Project   = var.project_name
    ManagedBy = "Terraform"
  }

  video_bucket_name             = "${var.project_name}-videos-${var.environment}"
  video_access_logs_bucket_name = "${local.video_bucket_name}-logs-${data.aws_caller_identity.current.account_id}"

  services = {
    "identity-service" = {
      database = "identity_db"
      username = "identity_svc"
    }
    "video-api" = {
      database = "video_db"
      username = "video_svc"
    }
    "notification-service" = {
      database = "notification_db"
      username = "notification_svc"
    }
  }
}

resource "aws_s3_bucket" "videos" {
  bucket = local.video_bucket_name

  tags = merge(local.common_tags, {
    Name = local.video_bucket_name
  })
}

resource "aws_s3_bucket" "video_access_logs" {
  bucket = local.video_access_logs_bucket_name

  tags = merge(local.common_tags, {
    Name = local.video_access_logs_bucket_name
  })
}

resource "aws_s3_bucket_public_access_block" "videos" {
  bucket = aws_s3_bucket.videos.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_public_access_block" "video_access_logs" {
  bucket = aws_s3_bucket.video_access_logs.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "videos" {
  bucket = aws_s3_bucket.videos.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_ownership_controls" "video_access_logs" {
  bucket = aws_s3_bucket.video_access_logs.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "videos" {
  bucket = aws_s3_bucket.videos.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "video_access_logs" {
  bucket = aws_s3_bucket.video_access_logs.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "videos" {
  bucket = aws_s3_bucket.videos.id

  rule {
    id     = "expire-uploads"
    status = "Enabled"

    filter {
      prefix = "uploads/"
    }

    expiration {
      days = 7
    }
  }

  rule {
    id     = "expire-results"
    status = "Enabled"

    filter {
      prefix = "results/"
    }

    expiration {
      days = 30
    }
  }

  rule {
    id     = "abort-incomplete-multipart-uploads"
    status = "Enabled"

    filter {}

    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "video_access_logs" {
  bucket = aws_s3_bucket.video_access_logs.id

  rule {
    id     = "expire-access-logs"
    status = "Enabled"

    filter {
      prefix = "video-bucket/"
    }

    expiration {
      days = 90
    }
  }
}

resource "aws_s3_bucket_logging" "videos" {
  bucket        = aws_s3_bucket.videos.id
  target_bucket = aws_s3_bucket.video_access_logs.id
  target_prefix = "video-bucket/"

  depends_on = [aws_s3_bucket_policy.video_access_logs]
}

resource "aws_s3_bucket_cors_configuration" "videos" {
  bucket = aws_s3_bucket.videos.id

  cors_rule {
    allowed_headers = ["*"]
    allowed_methods = ["GET", "PUT"]
    allowed_origins = var.video_storage_cors_allowed_origins
    expose_headers  = ["ETag"]
    max_age_seconds = 3000
  }
}

resource "aws_s3_bucket_policy" "videos" {
  bucket = aws_s3_bucket.videos.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "DenyInsecureTransport"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource = [
          aws_s3_bucket.videos.arn,
          "${aws_s3_bucket.videos.arn}/*",
        ]
        Condition = {
          Bool = {
            "aws:SecureTransport" = "false"
          }
        }
      },
      {
        Sid       = "VideoApiUpload"
        Effect    = "Allow"
        Principal = { AWS = var.video_api_irsa_role_arn }
        Action    = ["s3:GetObject", "s3:PutObject"]
        Resource  = "${aws_s3_bucket.videos.arn}/uploads/*"
      },
      {
        Sid       = "VideoApiDownload"
        Effect    = "Allow"
        Principal = { AWS = var.video_api_irsa_role_arn }
        Action    = ["s3:GetObject"]
        Resource  = "${aws_s3_bucket.videos.arn}/results/*"
      },
      {
        Sid       = "VideoProcessorReadUploads"
        Effect    = "Allow"
        Principal = { AWS = var.video_processor_irsa_role_arn }
        Action    = ["s3:GetObject"]
        Resource  = "${aws_s3_bucket.videos.arn}/uploads/*"
      },
      {
        Sid       = "VideoApiListBucket"
        Effect    = "Allow"
        Principal = { AWS = var.video_api_irsa_role_arn }
        Action    = ["s3:ListBucket"]
        Resource  = aws_s3_bucket.videos.arn
      },
      {
        Sid       = "VideoProcessorListBucket"
        Effect    = "Allow"
        Principal = { AWS = var.video_processor_irsa_role_arn }
        Action    = ["s3:ListBucket"]
        Resource  = aws_s3_bucket.videos.arn
      },
      {
        Sid       = "VideoProcessorReadExistingResults"
        Effect    = "Allow"
        Principal = { AWS = var.video_processor_irsa_role_arn }
        Action    = ["s3:GetObject"]
        Resource  = "${aws_s3_bucket.videos.arn}/results/*"
      },
      {
        Sid       = "VideoProcessorWriteResults"
        Effect    = "Allow"
        Principal = { AWS = var.video_processor_irsa_role_arn }
        Action = [
          "s3:AbortMultipartUpload",
          "s3:ListMultipartUploadParts",
          "s3:PutObject",
        ]
        Resource = "${aws_s3_bucket.videos.arn}/results/*"
      },
    ]
  })
}

resource "aws_s3_bucket_policy" "video_access_logs" {
  bucket = aws_s3_bucket.video_access_logs.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AllowS3ServerAccessLogDelivery"
        Effect    = "Allow"
        Principal = { Service = "logging.s3.amazonaws.com" }
        Action    = "s3:PutObject"
        Resource  = "${aws_s3_bucket.video_access_logs.arn}/video-bucket/*"
        Condition = {
          ArnLike = {
            "aws:SourceArn" = aws_s3_bucket.videos.arn
          }
          StringEquals = {
            "aws:SourceAccount" = data.aws_caller_identity.current.account_id
          }
        }
      },
      {
        Sid       = "DenyInsecureTransport"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource = [
          aws_s3_bucket.video_access_logs.arn,
          "${aws_s3_bucket.video_access_logs.arn}/*",
        ]
        Condition = {
          Bool = {
            "aws:SecureTransport" = "false"
          }
        }
      },
    ]
  })
}

resource "aws_db_subnet_group" "this" {
  name       = "${var.project_name}-db"
  subnet_ids = data.aws_subnets.private.ids

  lifecycle {
    precondition {
      condition     = length(data.aws_subnets.private.ids) >= 2
      error_message = "Expected at least two private subnets tagged kubernetes.io/role/internal-elb=1 in the EKS VPC; apply fiapx-infra-k8s first."
    }
  }

  tags = merge(local.common_tags, {
    Name = "${var.project_name}-db-subnet-group"
  })
}

resource "aws_security_group" "rds" {
  name        = "${var.project_name}-rds"
  description = "PostgreSQL access from the FIAP X EKS cluster security group only"
  vpc_id      = data.aws_vpc.eks.id

  lifecycle {
    precondition {
      condition     = length(data.aws_security_groups.eks_nodes.ids) == 1
      error_message = "Expected exactly one EKS node security group tagged Name=${var.cluster_name}-node; apply fiapx-infra-k8s first."
    }
  }

  ingress {
    description     = "PostgreSQL from EKS worker nodes"
    from_port       = 5432
    to_port         = 5432
    protocol        = "tcp"
    security_groups = data.aws_security_groups.eks_nodes.ids
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(local.common_tags, {
    Name = "${var.project_name}-rds-sg"
  })
}

resource "aws_db_instance" "this" {
  identifier                  = "${var.project_name}-postgres"
  engine                      = "postgres"
  engine_version              = var.postgres_engine_version
  instance_class              = var.db_instance_class
  allocated_storage           = var.allocated_storage
  username                    = var.master_username
  manage_master_user_password = true

  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = [aws_security_group.rds.id]

  publicly_accessible        = false
  storage_encrypted          = true
  auto_minor_version_upgrade = true
  backup_retention_period    = 1
  multi_az                   = false
  deletion_protection        = false
  skip_final_snapshot        = true
  copy_tags_to_snapshot      = true

  tags = merge(local.common_tags, {
    Name = "${var.project_name}-postgres"
  })
}

resource "random_password" "service" {
  for_each = local.services

  length  = 32
  special = false
}

resource "aws_secretsmanager_secret" "service" {
  for_each = local.services

  name        = "${var.project_name}/${each.key}/database"
  description = "PostgreSQL credentials for ${each.key}"

  tags = local.common_tags
}

resource "aws_secretsmanager_secret_version" "service" {
  for_each = local.services

  secret_id = aws_secretsmanager_secret.service[each.key].id
  secret_string = jsonencode({
    engine   = "postgres"
    host     = aws_db_instance.this.address
    port     = aws_db_instance.this.port
    dbname   = each.value.database
    username = each.value.username
    password = random_password.service[each.key].result
  })
}

resource "aws_ssm_parameter" "endpoint" {
  name        = "/${var.project_name}/database/endpoint"
  description = "Private RDS PostgreSQL endpoint for FIAP X"
  type        = "String"
  value       = aws_db_instance.this.address

  tags = local.common_tags
}

resource "aws_ssm_parameter" "port" {
  name        = "/${var.project_name}/database/port"
  description = "RDS PostgreSQL port for FIAP X"
  type        = "String"
  value       = tostring(aws_db_instance.this.port)

  tags = local.common_tags
}

resource "aws_ssm_parameter" "database_name" {
  for_each = local.services

  name        = "/${var.project_name}/database/${each.key}/name"
  description = "Logical PostgreSQL database for ${each.key}"
  type        = "String"
  value       = each.value.database

  tags = local.common_tags
}

resource "aws_ssm_parameter" "service_secret_arn" {
  for_each = aws_secretsmanager_secret.service

  name        = "/${var.project_name}/database/${each.key}/secret-arn"
  description = "Secrets Manager ARN for ${each.key} PostgreSQL credentials"
  type        = "String"
  value       = each.value.arn

  tags = local.common_tags
}
