################################################################################
# PlanManagement - Deploiement AWS EC2 Windows Server 2022
# Stack : Next.js (port 3000) + ASP.NET Core (port 5000) + SQL Server 2022
# Instance : t2.large - 2 vCPU / 8 GB RAM
################################################################################

terraform {
  required_version = ">= 1.3.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

################################################################################
# AMI : Windows Server 2022 - derniere version Amazon officielle
################################################################################
data "aws_ami" "windows_2022" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["Windows_Server-2022-English-Full-Base-*"]
  }
  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
  filter {
    name   = "architecture"
    values = ["x86_64"]
  }
}

################################################################################
# RESEAU - VPC / Subnet / Internet Gateway / Route Table
################################################################################
resource "aws_vpc" "main" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_hostnames = true
  enable_dns_support   = true
  tags = { Name = "${var.project_name}-vpc", Project = var.project_name }
}

resource "aws_internet_gateway" "igw" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "${var.project_name}-igw", Project = var.project_name }
}

resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.1.0/24"
  availability_zone       = "${var.aws_region}a"
  map_public_ip_on_launch = true
  tags = { Name = "${var.project_name}-subnet-public", Project = var.project_name }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.igw.id
  }
  tags = { Name = "${var.project_name}-rt", Project = var.project_name }
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

################################################################################
# ELASTIC IP
################################################################################
resource "aws_eip" "app" {
  domain     = "vpc"
  depends_on = [aws_internet_gateway.igw]
  tags       = { Name = "${var.project_name}-eip", Project = var.project_name }
}

resource "aws_eip_association" "app" {
  instance_id   = aws_instance.app_server.id
  allocation_id = aws_eip.app.id
}

################################################################################
# SECURITY GROUP
################################################################################
resource "aws_security_group" "app" {
  name        = "${var.project_name}-sg"
  description = "PlanManagement - all application ports"
  vpc_id      = aws_vpc.main.id

  ingress {
    description = "Next.js Frontend port 3000"
    from_port   = 3000
    to_port     = 3000
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  ingress {
    description = "ASP.NET Core API HTTP port 5000"
    from_port   = 5000
    to_port     = 5000
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  ingress {
    description = "ASP.NET Core API HTTPS port 5001"
    from_port   = 5001
    to_port     = 5001
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  ingress {
    description = "HTTP"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  ingress {
    description = "HTTPS"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  ingress {
    description = "SQL Server 2022"
    from_port   = 1433
    to_port     = 1433
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  ingress {
    description = "RDP"
    from_port   = 3389
    to_port     = 3389
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  ingress {
    description = "WinRM HTTP"
    from_port   = 5985
    to_port     = 5985
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  ingress {
    description = "WinRM HTTPS"
    from_port   = 5986
    to_port     = 5986
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  ingress {
    description = "ICMP"
    from_port   = -1
    to_port     = -1
    protocol    = "icmp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${var.project_name}-sg", Project = var.project_name }
}

################################################################################
# IAM — Reutilise LabRole existant (AWS Academy interdit iam:CreateRole)
################################################################################
data "aws_iam_role" "lab_role" {
  name = "LabRole"
}

data "aws_iam_instance_profile" "lab_profile" {
  name = "LabInstanceProfile"
}

################################################################################
# S3 BUCKET — Heberge le script userdata.ps1
################################################################################
resource "aws_s3_bucket" "scripts" {
  bucket        = var.s3_bucket_name
  force_destroy = true
  tags          = { Name = "${var.project_name}-scripts", Project = var.project_name }
}

resource "aws_s3_bucket_ownership_controls" "scripts" {
  bucket = aws_s3_bucket.scripts.id
  rule { object_ownership = "BucketOwnerPreferred" }
}

resource "aws_s3_bucket_public_access_block" "scripts" {
  bucket                  = aws_s3_bucket.scripts.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# Upload automatique du script avec les variables injectees
resource "aws_s3_object" "userdata_script" {
  bucket  = aws_s3_bucket.scripts.id
  key     = "userdata.ps1"
  content = templatefile("${path.module}/scripts/userdata.ps1", {
    db_name       = var.db_name
    db_password   = var.db_sa_password
    bak_url       = var.db_backup_url
    frontend_repo = var.frontend_repo_url
    backend_repo  = var.backend_repo_url
    backend_port  = tostring(var.backend_port)
    frontend_port = tostring(var.frontend_port)
  })
  content_type = "text/plain"
  tags         = { Project = var.project_name }
}

################################################################################
# INSTANCE EC2
# Le bootstrap user_data (< 1 KB) fait deux choses :
#   1. Telecharge install.ps1 depuis S3
#   2. Cree une tache planifiee qui ouvre une FENETRE POWERSHELL VISIBLE
#      des le premier logon RDP — chaque etape s'affiche en direct
################################################################################
resource "aws_instance" "app_server" {
  ami                    = data.aws_ami.windows_2022.id
  instance_type          = var.instance_type
  key_name               = var.key_name
  subnet_id              = aws_subnet.public.id
  vpc_security_group_ids = [aws_security_group.app.id]
  iam_instance_profile   = data.aws_iam_instance_profile.lab_profile.name

  root_block_device {
    volume_size           = 80
    volume_type           = "gp3"
    delete_on_termination = true
    encrypted             = false
    tags                  = { Name = "${var.project_name}-disk" }
  }

  user_data = base64encode(<<-USERDATA
    <powershell>
    $ErrorActionPreference = 'SilentlyContinue'
    $LogDir  = "C:\deployment"
    $LogFile = "$LogDir\bootstrap.log"
    New-Item -ItemType Directory -Force -Path $LogDir | Out-Null

    function Write-BLog {
        param([string]$Msg)
        $e = "[$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')] $Msg"
        Add-Content -Path $LogFile -Value $e
    }

    Write-BLog "=== BOOTSTRAP START ==="

    # 1. Attendre reseau disponible
    Start-Sleep -Seconds 15

    # 2. Telecharger install.ps1 depuis S3
    $dest   = "$LogDir\install.ps1"
    $bucket = "${var.s3_bucket_name}"
    $region = "${var.aws_region}"

    Write-BLog "Download s3://$bucket/userdata.ps1 -> $dest"
    $env:AWS_DEFAULT_REGION = $region
    aws s3 cp "s3://$bucket/userdata.ps1" $dest --region $region 2>&1 |
        ForEach-Object { Write-BLog "  aws: $_" }

    if (-not (Test-Path $dest)) {
        Write-BLog "ERREUR : telechargement echoue. Verifier IAM et bucket."
        exit 1
    }
    Write-BLog "Script telecharge OK : $dest"

    # 3. Creer un lanceur visible : ouvre PowerShell en foreground avec -NoExit
    #    => l'utilisateur voit chaque etape defiler en couleurs sur l'ecran
    $launcher = "$LogDir\launch_install.bat"
    Set-Content -Path $launcher -Encoding ASCII -Value @'
@echo off
title PLANMANAGEMENT - Installation en cours...
color 0A
echo.
echo  ============================================================
echo   PLANMANAGEMENT - Installation automatique
echo   NE FERMEZ PAS CETTE FENETRE
echo  ============================================================
echo.
powershell.exe -NoExit -ExecutionPolicy Bypass -NoProfile -File "C:\deployment\install.ps1"
'@
    Write-BLog "Lanceur cree : $launcher"

    # 4. Tache planifiee : se declenche AU LOGON (interactif), visible a l'ecran
    $taskName = "PlanManagement-Install"
    Unregister-ScheduledTask -TaskName $taskName -Confirm:$false 2>&1 | Out-Null

    $action = New-ScheduledTaskAction `
        -Execute  "cmd.exe" `
        -Argument "/C `"$launcher`""

    # Trigger : premier logon de tout utilisateur
    $trigger = New-ScheduledTaskTrigger -AtLogOn

    $settings = New-ScheduledTaskSettingsSet `
        -ExecutionTimeLimit (New-TimeSpan -Hours 2) `
        -MultipleInstances  IgnoreNew

    # RunLevel Highest = droits admin, LogonType Interactive = fenetre visible
    $principal = New-ScheduledTaskPrincipal `
        -UserId    "BUILTIN\Administrators" `
        -LogonType Interactive `
        -RunLevel  Highest

    Register-ScheduledTask `
        -TaskName  $taskName `
        -Action    $action `
        -Trigger   $trigger `
        -Settings  $settings `
        -Principal $principal `
        -Force | Out-Null

    Write-BLog "Tache '$taskName' enregistree. Connectez-vous en RDP pour demarrer."
    Write-BLog "=== BOOTSTRAP TERMINE ==="
    </powershell>
    <persist>true</persist>
  USERDATA
  )

  tags       = { Name = "${var.project_name}-server", Project = var.project_name }
  depends_on = [aws_internet_gateway.igw, aws_s3_object.userdata_script]
}
