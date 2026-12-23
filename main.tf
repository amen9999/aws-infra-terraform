# AMI Amazon Linux 2023 standard (agent SSM et AWS CLI inclus, pas l'image minimale)
data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
  }
}

# Security Group pour EC2 (Gitea uniquement, limite a l'IP admin)
resource "aws_security_group" "main" {
  name        = "${var.project_name}-sg"
  description = "Security group pour le projet stage"
  vpc_id      = aws_vpc.main.id

  ingress {
    description = "Gitea en HTTPS"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = [var.admin_cidr]
  }

  # Let's Encrypt valide le certificat depuis des IP variables et non publiees.
  # Caddy ne repond sur ce port que par le defi ACME ou une redirection vers HTTPS.
  # checkov:skip=CKV_AWS_260:Port 80 ouvert uniquement pour la validation du certificat et la redirection HTTPS
  ingress {
    description = "Validation du certificat et redirection vers HTTPS"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "HTTPS sortant : paquets, image Docker, API AWS"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "PostgreSQL vers les subnets prives (RDS)"
    from_port   = 5432
    to_port     = 5432
    protocol    = "tcp"
    cidr_blocks = [aws_subnet.private.cidr_block, aws_subnet.private2.cidr_block]
  }

  tags = {
    Name    = "${var.project_name}-sg"
    Project = var.project_name
  }
}

# Security Group pour RDS (accessible uniquement depuis EC2)
resource "aws_security_group" "rds" {
  name        = "${var.project_name}-rds-sg"
  description = "Security group pour RDS"
  vpc_id      = aws_vpc.main.id

  ingress {
    description     = "PostgreSQL depuis le security group EC2"
    from_port       = 5432
    to_port         = 5432
    protocol        = "tcp"
    security_groups = [aws_security_group.main.id]
  }

  # Aucune regle egress : RDS n'initie aucune connexion sortante

  tags = {
    Name    = "${var.project_name}-rds-sg"
    Project = var.project_name
  }
}

# Role IAM de l'EC2 : sauvegardes S3 + acces Session Manager (sans SSH)
resource "aws_iam_role" "ec2" {
  name = "${var.project_name}-ec2-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Action    = "sts:AssumeRole"
        Principal = { Service = "ec2.amazonaws.com" }
      }
    ]
  })
}

resource "aws_iam_role_policy" "s3_backup" {
  name = "${var.project_name}-s3-backup"
  role = aws_iam_role.ec2.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["s3:PutObject"]
        Resource = "${aws_s3_bucket.main.arn}/backups/*"
      },
      {
        Effect   = "Allow"
        Action   = ["s3:ListBucket"]
        Resource = aws_s3_bucket.main.arn
      },
      {
        Effect = "Allow"
        Action = [
          "secretsmanager:GetSecretValue"
        ]
        Resource = aws_secretsmanager_secret.rds.arn
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.ec2.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "ec2" {
  name = "${var.project_name}-ec2-profile"
  role = aws_iam_role.ec2.name
}

# Adresse de Gitea : le nom de domaine s'il est defini, sinon l'IP fixe
locals {
  gitea_host = var.domain_name != "" ? var.domain_name : aws_eip.main.public_ip
}

# IP publique fixe : le nom de domaine et le certificat HTTPS en dependent
resource "aws_eip" "main" {
  domain = "vpc"

  tags = {
    Name    = "${var.project_name}-eip"
    Project = var.project_name
  }
}

resource "aws_eip_association" "main" {
  instance_id   = aws_instance.main.id
  allocation_id = aws_eip.main.id
}

# EC2 Instance (Free Tier : t3.micro)
resource "aws_instance" "main" {
  ami                    = data.aws_ami.al2023.id
  instance_type          = "t3.micro"
  subnet_id              = aws_subnet.public.id
  vpc_security_group_ids = [aws_security_group.main.id]
  iam_instance_profile   = aws_iam_instance_profile.ec2.name
  ebs_optimized          = true

  # checkov:skip=CKV_AWS_126:Monitoring detaille payant, hors offre gratuite (metriques de base a 5 min suffisantes pour les alarmes)

  # IMDSv2 obligatoire : protege les identifiants du role contre les attaques SSRF
  metadata_options {
    http_endpoint = "enabled"
    http_tokens   = "required"
  }

  # Disque racine chiffre (cle geree par AWS, sans cout)
  root_block_device {
    encrypted = true
  }

  user_data = <<-EOF
    #!/bin/bash
    # Attend l'IP fixe : son association coupe les connexions en cours
    TOKEN=$(curl -s -X PUT http://169.254.169.254/latest/api/token -H "X-aws-ec2-metadata-token-ttl-seconds: 900")
    for i in $(seq 60); do
      IP=$(curl -s -H "X-aws-ec2-metadata-token: $TOKEN" http://169.254.169.254/latest/meta-data/public-ipv4)
      [ "$IP" = "${aws_eip.main.public_ip}" ] && break
      sleep 5
    done

    yum update -y
    yum install -y docker cronie python3
    systemctl start docker
    systemctl enable docker
    systemctl enable --now crond

    DB_SECRET=$(aws secretsmanager get-secret-value --secret-id ${aws_secretsmanager_secret.rds.name} --region ${var.aws_region} --query SecretString --output text)
    DB_USER=$(echo "$DB_SECRET" | python3 -c "import sys,json; print(json.load(sys.stdin)['username'])")
    DB_PASS=$(echo "$DB_SECRET" | python3 -c "import sys,json; print(json.load(sys.stdin)['password'])")

    docker network create web

    # Gitea n'est pas publie sur l'hote : seul Caddy y accede
    docker run -d \
      --name gitea \
      --network web \
      --restart unless-stopped \
      -e GITEA__server__DOMAIN=${local.gitea_host} \
      -e GITEA__server__ROOT_URL=https://${local.gitea_host}/ \
      -e GITEA__database__DB_TYPE=postgres \
      -e GITEA__database__HOST=${aws_db_instance.main.endpoint} \
      -e GITEA__database__NAME=stagedb \
      -e GITEA__database__USER=$DB_USER \
      -e GITEA__database__PASSWD=$DB_PASS \
      -e GITEA__database__SSL_MODE=require \
      -v /data/gitea:/data \
      gitea/gitea:1.26

    # Caddy : HTTPS avec un certificat Let's Encrypt (valable 6 jours, renouvele automatiquement)
    mkdir -p /etc/caddy /data/caddy
    cat > /etc/caddy/Caddyfile <<'CADDY'
    {
      # Les navigateurs n'envoient pas de nom de serveur (SNI) pour une adresse IP
      default_sni ${local.gitea_host}
    }

    https://${local.gitea_host} {
      tls {
        issuer acme {
          profile shortlived
          disable_tlsalpn_challenge
        }
      }
      reverse_proxy gitea:3000
    }
    CADDY

    docker run -d \
      --name caddy \
      --network web \
      --restart unless-stopped \
      -p 80:80 \
      -p 443:443 \
      -v /etc/caddy:/etc/caddy:ro \
      -v /data/caddy:/data \
      caddy:2.11

    cat > /usr/local/bin/backup-gitea.sh <<'SCRIPT'
    #!/bin/bash
    set -e
    TS=$(date +%Y%m%d-%H%M%S)
    tar czf /tmp/gitea-$TS.tar.gz -C /data gitea
    aws s3 cp /tmp/gitea-$TS.tar.gz s3://${aws_s3_bucket.main.bucket}/backups/gitea-$TS.tar.gz --region ${var.aws_region}
    rm -f /tmp/gitea-$TS.tar.gz
    SCRIPT
    chmod +x /usr/local/bin/backup-gitea.sh
    echo "0 3 * * * root /usr/local/bin/backup-gitea.sh >> /var/log/gitea-backup.log 2>&1" > /etc/cron.d/gitea-backup
  EOF

  tags = {
    Name    = "${var.project_name}-ec2"
    Project = var.project_name
  }
}

# S3 Bucket (sauvegardes Gitea)
resource "aws_s3_bucket" "main" {
  bucket        = "${var.project_name}-bucket-2025"
  force_destroy = true

  # checkov:skip=CKV_AWS_18:Journalisation des acces S3 non necessaire (bucket prive de sauvegardes)
  # checkov:skip=CKV_AWS_144:Replication inter-regions hors perimetre et payante
  # checkov:skip=CKV2_AWS_62:Notifications d'evenements S3 non necessaires

  tags = {
    Name    = "${var.project_name}-bucket"
    Project = var.project_name
  }
}

resource "aws_s3_bucket_versioning" "main" {
  bucket = aws_s3_bucket.main.id
  versioning_configuration {
    status = "Enabled"
  }
}

# Blocage de tout acces public au bucket
resource "aws_s3_bucket_public_access_block" "main" {
  bucket                  = aws_s3_bucket.main.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# Chiffrement par defaut avec KMS (cle geree par AWS) et S3 Bucket Key
resource "aws_s3_bucket_server_side_encryption_configuration" "main" {
  bucket = aws_s3_bucket.main.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "aws:kms"
    }
    bucket_key_enabled = true
  }
}

# Cycle de vie : suppression des anciennes sauvegardes
resource "aws_s3_bucket_lifecycle_configuration" "main" {
  bucket = aws_s3_bucket.main.id

  rule {
    id     = "expiration-sauvegardes"
    status = "Enabled"

    filter {
      prefix = "backups/"
    }

    expiration {
      days = 90
    }

    noncurrent_version_expiration {
      noncurrent_days = 30
    }
  }

  rule {
    id     = "nettoyage-uploads-incomplets"
    status = "Enabled"

    filter {}

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }

  depends_on = [aws_s3_bucket_versioning.main]
}

# RDS PostgreSQL (Free Tier)
resource "aws_db_instance" "main" {
  identifier             = "${var.project_name}-db"
  engine                 = "postgres"
  engine_version         = "15"
  instance_class         = "db.t3.micro"
  allocated_storage      = 20
  storage_type           = "gp2"
  db_name                = "stagedb"
  username               = "adminuser"
  password               = var.db_password
  skip_final_snapshot    = true
  publicly_accessible    = false
  db_subnet_group_name   = aws_db_subnet_group.main.name
  vpc_security_group_ids = [aws_security_group.rds.id]

  storage_encrypted          = true
  auto_minor_version_upgrade = true
  copy_tags_to_snapshot      = true

  # Sauvegarde quotidienne (heures UTC), avant celle des fichiers Gitea a 3 h
  backup_retention_period = var.db_backup_retention_days
  backup_window           = "02:00-02:30"
  maintenance_window      = "sun:04:00-sun:05:00"

  # checkov:skip=CKV_AWS_293:Protection contre la suppression desactivee pour permettre terraform destroy (environnement de demonstration)
  # checkov:skip=CKV_AWS_157:Multi-AZ hors offre gratuite ; limite documentee (pas de haute disponibilite)
  # checkov:skip=CKV_AWS_353:Performance Insights non necessaire pour ce projet
  # checkov:skip=CKV_AWS_118:Enhanced Monitoring payant (CloudWatch Logs) et role IAM supplementaire
  # checkov:skip=CKV_AWS_129:Export des journaux RDS vers CloudWatch payant, non necessaire ici
  # checkov:skip=CKV2_AWS_30:Journalisation des requetes non necessaire (parameter group dedie)
  # checkov:skip=CKV_AWS_161:Gitea s'authentifie par mot de passe stocke dans Secrets Manager

  tags = {
    Name    = "${var.project_name}-rds"
    Project = var.project_name
  }
}

# RDS Subnet Group
resource "aws_db_subnet_group" "main" {
  name       = "${var.project_name}-db-subnet-group"
  subnet_ids = [aws_subnet.private.id, aws_subnet.private2.id]

  tags = {
    Name    = "${var.project_name}-db-subnet-group"
    Project = var.project_name
  }
}

# Notifications par email (SNS)
resource "aws_sns_topic" "alerts" {
  name = "${var.project_name}-alerts"

  # checkov:skip=CKV_AWS_26:Le chiffrement avec la cle geree aws/sns empeche CloudWatch de publier ; une cle KMS dediee serait payante
}

resource "aws_sns_topic_subscription" "email" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

# CloudWatch Alarm - CPU EC2
resource "aws_cloudwatch_metric_alarm" "cpu_high" {
  alarm_name          = "${var.project_name}-cpu-high"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 2
  metric_name         = "CPUUtilization"
  namespace           = "AWS/EC2"
  period              = 120
  statistic           = "Average"
  threshold           = 80
  alarm_description   = "Alerte si CPU EC2 depasse 80%"
  alarm_actions       = [aws_sns_topic.alerts.arn]

  dimensions = {
    InstanceId = aws_instance.main.id
  }

  tags = {
    Name    = "${var.project_name}-cpu-alarm"
    Project = var.project_name
  }
}

resource "aws_cloudwatch_metric_alarm" "status_check_failed" {
  alarm_name          = "${var.project_name}-status-check"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "StatusCheckFailed"
  namespace           = "AWS/EC2"
  period              = 60
  statistic           = "Maximum"
  threshold           = 0
  alarm_description   = "Alerte si les controles de statut EC2 echouent"
  alarm_actions       = [aws_sns_topic.alerts.arn]

  dimensions = {
    InstanceId = aws_instance.main.id
  }

  tags = {
    Name    = "${var.project_name}-status-check"
    Project = var.project_name
  }
}

resource "aws_cloudwatch_metric_alarm" "rds_storage_low" {
  alarm_name          = "${var.project_name}-rds-storage-low"
  comparison_operator = "LessThanThreshold"
  evaluation_periods  = 1
  metric_name         = "FreeStorageSpace"
  namespace           = "AWS/RDS"
  period              = 300
  statistic           = "Average"

  threshold = 2147483648 # 2 Go

  alarm_description = "Alerte si moins de 2 Go restent sur RDS"

  alarm_actions = [aws_sns_topic.alerts.arn]

  dimensions = {
    DBInstanceIdentifier = aws_db_instance.main.identifier
  }

  tags = {
    Name    = "${var.project_name}-rds-storage-low"
    Project = var.project_name
  }
}

resource "aws_secretsmanager_secret" "rds" {
  name                    = "${var.project_name}-rds-secret"
  recovery_window_in_days = 0

  # checkov:skip=CKV_AWS_149:Chiffrement avec la cle geree par AWS ; une cle KMS dediee serait payante
  # checkov:skip=CKV2_AWS_57:Rotation automatique non configuree (necessite une fonction Lambda) ; perspective documentee

  tags = {
    Project = var.project_name
  }
}
resource "aws_secretsmanager_secret_version" "rds" {
  secret_id = aws_secretsmanager_secret.rds.id

  secret_string = jsonencode({
    username = "adminuser"
    password = var.db_password
  })
}
