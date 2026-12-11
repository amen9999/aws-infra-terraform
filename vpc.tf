data "aws_availability_zones" "available" {
  # checkov:skip=CKV_AWS_394:Zones choisies dynamiquement par index pour rendre le code portable entre regions
  state = "available"
}
# VPC personnalisee
resource "aws_vpc" "main" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_hostnames = true
  enable_dns_support   = true

  # checkov:skip=CKV2_AWS_11:VPC Flow Logs payants (stockage des journaux) ; perspective documentee

  tags = {
    Name    = "${var.project_name}-vpc"
    Project = var.project_name
  }
}

# Subnet public
resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.1.0/24"
  availability_zone       = data.aws_availability_zones.available.names[0]
  map_public_ip_on_launch = true

  # checkov:skip=CKV_AWS_130:Subnet public volontaire : l'instance Gitea doit etre joignable depuis l'IP de l'administrateur

  tags = {
    Name    = "${var.project_name}-subnet-public"
    Project = var.project_name
  }
}

# Subnet prive
resource "aws_subnet" "private" {
  vpc_id            = aws_vpc.main.id
  cidr_block        = "10.0.2.0/24"
  availability_zone = data.aws_availability_zones.available.names[0]

  tags = {
    Name    = "${var.project_name}-subnet-private"
    Project = var.project_name
  }
}

# Subnet prive 2 (AZ differente pour RDS)
resource "aws_subnet" "private2" {
  vpc_id            = aws_vpc.main.id
  cidr_block        = "10.0.3.0/24"
  availability_zone = data.aws_availability_zones.available.names[1]

  tags = {
    Name    = "${var.project_name}-subnet-private2"
    Project = var.project_name
  }
}

# Internet Gateway
resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name    = "${var.project_name}-igw"
    Project = var.project_name
  }
}

# Route Table publique
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }

  tags = {
    Name    = "${var.project_name}-rt-public"
    Project = var.project_name
  }
}

# Association Route Table avec Subnet public
resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

# Security group par defaut du VPC : aucune regle (tout le trafic est bloque)
resource "aws_default_security_group" "default" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name    = "${var.project_name}-default-sg-locked"
    Project = var.project_name
  }
}
