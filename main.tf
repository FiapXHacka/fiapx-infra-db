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

locals {
  common_tags = {
    Project   = var.project_name
    ManagedBy = "Terraform"
  }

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

resource "aws_db_subnet_group" "this" {
  name       = "${var.project_name}-db"
  subnet_ids = data.aws_subnets.private.ids

  tags = merge(local.common_tags, {
    Name = "${var.project_name}-db-subnet-group"
  })
}

resource "aws_security_group" "rds" {
  name        = "${var.project_name}-rds"
  description = "PostgreSQL access from the FIAP X EKS cluster security group only"
  vpc_id      = data.aws_vpc.eks.id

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
