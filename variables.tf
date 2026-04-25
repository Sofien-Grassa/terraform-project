################################################################################
# variables.tf — PlanManagement (Next.js + ASP.NET Core + SQL Server 2022)
################################################################################

variable "aws_region" {
  description = "Région AWS cible (AWS Academy : généralement us-east-1)"
  type        = string
  default     = "us-east-1"
}

variable "project_name" {
  description = "Nom du projet — préfixe toutes les ressources AWS"
  type        = string
  default     = "planmanagement"
}

variable "instance_type" {
  description = "Type d'instance EC2 (Windows + SQL Server nécessite min. t2.large)"
  type        = string
  default     = "t2.large"
}

variable "key_name" {
  description = "Nom de la clé SSH enregistrée dans AWS"
  type        = string
  default     = "vockey"
}

# ── S3 ───────────────────────────────────────────────────────────────────────
variable "s3_bucket_name" {
  description = "Nom du bucket S3 qui hébergera le script userdata.ps1 (doit être globalement unique)"
  type        = string
  default     = "planmanagement-scripts-userdata"
}

# ── Base de données ──────────────────────────────────────────────────────────
variable "db_name" {
  description = "Nom de la base SQL Server à restaurer"
  type        = string
  default     = "PlanManagementDB"
}

variable "db_sa_password" {
  description = "Mot de passe SQL Server pour le compte SA"
  type        = string
  default     = "pl@nmanagement123"
  sensitive   = true
}

variable "db_backup_url" {
  description = "URL de téléchargement du fichier .bak"
  type        = string
  default     = "https://github.com/Sofien-Grassa/PFE_Cycle_Backend/releases/download/v1.0/PlanManagementDB.bak"
}

# ── Dépôts Git ───────────────────────────────────────────────────────────────
variable "frontend_repo_url" {
  description = "URL Git du frontend Next.js"
  type        = string
  default     = "https://github.com/Sofien-Grassa/PFE_Cycle_Frontend.git"
}

variable "backend_repo_url" {
  description = "URL Git du backend ASP.NET Core"
  type        = string
  default     = "https://github.com/Sofien-Grassa/PFE_Cycle_Backend.git"
}

# ── Ports ────────────────────────────────────────────────────────────────────
variable "frontend_port" {
  description = "Port d'écoute Next.js"
  type        = number
  default     = 3000
}

variable "backend_port" {
  description = "Port d'écoute ASP.NET Core"
  type        = number
  default     = 5000
}
