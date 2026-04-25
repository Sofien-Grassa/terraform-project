################################################################################
# outputs.tf — Informations affichées après terraform apply
################################################################################

output "elastic_ip" {
  description = "Adresse IP publique fixe de l'instance"
  value       = aws_eip.app.public_ip
}

output "frontend_url" {
  description = "🌐 URL Frontend Next.js — PlanManagement"
  value       = "http://${aws_eip.app.public_ip}:${var.frontend_port}"
}

output "backend_api_url" {
  description = "🔧 URL API ASP.NET Core"
  value       = "http://${aws_eip.app.public_ip}:${var.backend_port}"
}

output "rdp_address" {
  description = "🖥️  Adresse Bureau à Distance (RDP)"
  value       = "${aws_eip.app.public_ip}:3389"
}

output "rdp_username" {
  description = "Nom d'utilisateur RDP"
  value       = "Administrator"
}

output "rdp_password_hint" {
  description = "Récupérer le mot de passe RDP"
  value       = "AWS Console > EC2 > Votre instance > Actions > Security > Get Windows Password (nécessite votre clé privée)"
}

output "sql_connection_string" {
  description = "🗄️  Chaîne de connexion SQL Server (sensitive)"
  value       = "Server=${aws_eip.app.public_ip},1433;Database=${var.db_name};User Id=sa;Password=${var.db_sa_password};TrustServerCertificate=True;MultipleActiveResultSets=true;"
  sensitive   = true
}

output "installation_note" {
  description = "⏱️  Durée d'installation"
  value       = "Le script d'installation s'exécute en arrière-plan. Attendez 20-30 minutes après 'terraform apply' avant d'accéder aux URLs."
}

output "log_location" {
  description = "📋 Logs d'installation sur l'instance"
  value       = "C:\\deployment\\install.log (accessible via RDP)"
}
