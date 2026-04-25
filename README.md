# 🚀 PlanManagement — Déploiement AWS avec Terraform
**Stack :** Next.js 14 (port 3000) · ASP.NET Core 8 (port 5000) · SQL Server 2022 · Windows Server 2022 · EC2 t2.large

---

## Architecture déployée

```
                        INTERNET
                            │
                    ┌───────▼────────┐
                    │  Elastic IP    │  ← IP fixe (ne change pas)
                    └───────┬────────┘
                            │
              ┌─────────────▼─────────────┐
              │      Security Group        │
              │  80 · 443 · 3000 · 5000   │
              │  5001 · 1433 · 3389 · ... │
              └─────────────┬─────────────┘
                            │
        ┌───────────────────▼───────────────────┐
        │      EC2 — Windows Server 2022         │
        │         t2.large (2vCPU / 8GB)         │
        │   ┌─────────────────────────────────┐  │
        │   │  🌐 Next.js          :3000       │  │
        │   │  🔧 ASP.NET Core     :5000       │  │
        │   │  🗄️  SQL Server 2022  :1433       │  │
        │   └─────────────────────────────────┘  │
        │              Disque : 80 Go gp3         │
        └───────────────────────────────────────┘
```

---

## Prérequis locaux

### 1. Terraform ≥ 1.3
```bash
# Windows
choco install terraform

# Linux / macOS
brew install terraform
```

### 2. AWS CLI + credentials AWS Academy
```bash
# ~/.aws/credentials  (mettre à jour à chaque session Academy)
[default]
aws_access_key_id     = ASIA...
aws_secret_access_key = ...
aws_session_token     = ...
```

> ⚠️ **AWS Academy** expire toutes les **4 heures**. Relancez `terraform apply` après avoir mis à jour vos credentials.

### 3. Clé SSH
```bash
ssh-keygen -t rsa -b 4096 -f ~/.ssh/id_rsa
# La clé publique ~/.ssh/id_rsa.pub sera uploadée sur AWS
```

---

## Structure des fichiers

```
terraform-planmanagement/
├── main.tf              # VPC · Subnet · IGW · EIP · SG · EC2
├── variables.tf         # Définition de toutes les variables
├── outputs.tf           # URLs affichées après terraform apply
├── terraform.tfvars     # Vos valeurs (⚠️ ne pas committer)
├── .gitignore
├── README.md
└── scripts/
    └── userdata.ps1     # Script PowerShell d'installation (20-30 min)
```

---

## Déploiement pas à pas

### Étape 1 — Configurer vos credentials AWS Academy
```bash
aws configure
# Ou éditez directement ~/.aws/credentials
```

### Étape 2 — Adapter terraform.tfvars
```hcl
aws_region      = "us-east-1"          # Votre région AWS Academy
public_key_path = "~/.ssh/id_rsa.pub"  # Votre clé publique locale
instance_type   = "t2.large"
```

### Étape 3 — Déployer
```bash
terraform init     # Télécharge le provider AWS
terraform plan     # Aperçu de ce qui sera créé
terraform apply -auto-approve   # Déploiement !
```

### Étape 4 — Récupérer les URLs
Terraform affiche à la fin :
```
elastic_ip      = "X.X.X.X"
frontend_url    = "http://X.X.X.X:3000"   ← URL de votre app
backend_api_url = "http://X.X.X.X:5000"
rdp_address     = "X.X.X.X:3389"
```

### Étape 5 — Attendre l'installation automatique
⏱️ **20 à 30 minutes** au premier démarrage.

Le script installe dans l'ordre :
| # | Ce qui s'installe |
|---|-------------------|
| 1 | WinRM |
| 2 | Pare-feu Windows (ports) |
| 3 | Chocolatey |
| 4 | Git |
| 5 | Node.js 20 LTS |
| 6 | .NET SDK 8.0 |
| 7 | NSSM |
| 8 | SQL Server 2022 Developer |
| 9 | Restauration `PlanManagementDB.bak` |
| 10 | Clone + publish Backend ASP.NET Core |
| 11 | Clone + `next build` + service Frontend |
| 12 | Fichier résumé sur le Bureau |

---

## Accès à l'application

| Service | URL / Adresse |
|---------|--------------|
| 🌐 **Frontend Next.js** | `http://VOTRE_IP:3000` |
| 🔧 **API ASP.NET Core** | `http://VOTRE_IP:5000` |
| 🗄️ **SQL Server 2022** | `VOTRE_IP,1433` · login: `sa` |
| 🖥️ **Bureau à distance** | `VOTRE_IP:3389` · user: `Administrator` |

### Récupérer le mot de passe Administrator (RDP)
1. AWS Console → EC2 → Votre instance
2. **Actions → Security → Get Windows Password**
3. Collez votre clé privée (`~/.ssh/id_rsa`)
4. Copiez le mot de passe généré

---

## Suivi de l'installation (via RDP)

Une fois connecté en RDP :
```powershell
# Suivre les logs en temps réel
Get-Content C:\deployment\install.log -Wait -Tail 30

# Voir l'état des services
Get-Service PlanManagement*

# Voir les ports en écoute
netstat -an | findstr "3000 5000 1433"
```

---

## Mise à jour de l'application (sans recréer l'instance)

### Frontend Next.js
```powershell
Stop-Service PlanManagementFrontend
cd C:\apps\frontend
git pull
npm install --legacy-peer-deps
npm run build
Start-Service PlanManagementFrontend
```

### Backend ASP.NET Core
```powershell
Stop-Service PlanManagementAPI
cd C:\apps\backend
git pull
dotnet publish -c Release -o C:\apps\backend-published
Start-Service PlanManagementAPI
```

---

## Gestion des coûts AWS Academy

```bash
# Détruire toute l'infrastructure (économise vos crédits)
terraform destroy -auto-approve
```

> 💡 L'Elastic IP est **gratuite** tant qu'elle est associée à une instance en cours d'exécution. Elle devient payante si l'instance est arrêtée.

**Coût estimé :** t2.large ≈ $0.094/heure (~$2.26/jour)

---

## Troubleshooting

### L'app n'est pas accessible après 30 min
```powershell
# Via RDP : vérifier les services
Get-Service PlanManagement*
# Relire les logs
Get-Content C:\deployment\install.log | Select-Object -Last 50
# Vérifier les ports
netstat -an | findstr "3000 5000 1433"
```

### Erreur de connexion SQL Server
```powershell
# Tester la connexion locale
sqlcmd -S localhost -U sa -P "pl@nmanagement123" -Q "SELECT @@VERSION"
# Vérifier le service
Get-Service MSSQLSERVER
Start-Service MSSQLSERVER
```

### Next.js ne démarre pas
```powershell
# Voir les logs du service
Get-Content C:\deployment\frontend-stderr.log
# Tester manuellement
cd C:\apps\frontend
node node_modules\next\dist\bin\next start -p 3000
```

### Régénérer la solution avec une nouvelle IP
Si vous détruisez et recréez l'infrastructure, l'IP changera.
Mettez à jour les `.env` du frontend :
```powershell
$newIp = (Invoke-RestMethod http://169.254.169.254/latest/meta-data/public-ipv4)
(Get-Content C:\apps\frontend\.env.production) -replace 'http://[^:]+:', "http://$($newIp):" |
    Set-Content C:\apps\frontend\.env.production
cd C:\apps\frontend && npm run build
Restart-Service PlanManagementFrontend
```
