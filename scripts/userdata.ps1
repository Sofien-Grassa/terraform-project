<powershell>
Set-ExecutionPolicy Bypass -Scope Process -Force
[System.Net.ServicePointManager]::SecurityProtocol = `
    [System.Net.ServicePointManager]::SecurityProtocol -bor 3072

################################################################################
# REPERTOIRES ET LOGGING
################################################################################
$LogDir  = "C:\deployment"
$AppsDir = "C:\apps"
$LogFile = "$LogDir\install.log"

New-Item -ItemType Directory -Force -Path $LogDir  | Out-Null
New-Item -ItemType Directory -Force -Path $AppsDir | Out-Null

function Write-Log {
    param([string]$Message, [string]$Level = "INFO")
    $ts    = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $entry = "[$ts][$Level] $Message"
    Write-Host $entry
    Add-Content -Path $LogFile -Value $entry
}
function Write-Step {
    param([string]$StepNumber, [string]$Title)
    $line = "=" * 70
    Write-Log $line
    Write-Log "  ETAPE $StepNumber : $Title"
    Write-Log $line
}
function Write-SubStep { param([string]$Message); Write-Log "  >>> $Message" }
function Write-OK      { param([string]$Message); Write-Log "  [OK] $Message" "SUCCESS" }
function Write-Fail    { param([string]$Message); Write-Log "  [ERREUR] $Message" "ERROR" }
function Refresh-Path  {
    $env:Path = [System.Environment]::GetEnvironmentVariable("Path","Machine") + ";" +
                [System.Environment]::GetEnvironmentVariable("Path","User")
}
function Test-CommandExists { param([string]$Command)
    return ($null -ne (Get-Command $Command -ErrorAction SilentlyContinue))
}

# ── Fonction : demarrer un service avec retry + test HTTP ────────────────────
function Start-ServiceWithRetry {
    param(
        [string]$ServiceName,
        [string]$Port,
        [string]$StderrLog,
        [int]$MaxAttempts = 3
    )

    $started = $false
    for ($attempt = 1; $attempt -le $MaxAttempts; $attempt++) {
        Write-SubStep "Tentative $attempt/$MaxAttempts de demarrage $ServiceName..."
        Start-Service -Name $ServiceName -ErrorAction SilentlyContinue
        Start-Sleep   -Seconds 10
        $svc = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
        Write-Log "    Statut service : $($svc.Status)"

        if ($svc.Status -eq "Running") {
            $started = $true
            Write-OK "Service $ServiceName est Running (tentative $attempt)."
            break
        } else {
            Write-Fail "Tentative $attempt echouee. Statut : $($svc.Status)"
            if (Test-Path $StderrLog) {
                Write-SubStep "  Derniers logs stderr :"
                Get-Content $StderrLog -Tail 15 -ErrorAction SilentlyContinue |
                    ForEach-Object { Write-Log "    [stderr] $_" }
            }
            if ($attempt -lt $MaxAttempts) {
                nssm stop $ServiceName confirm 2>&1 | Out-Null
                Start-Sleep -Seconds 5
            }
        }
    }

    if (-not $started) {
        Write-Fail "$ServiceName n'a pas pu demarrer apres $MaxAttempts tentatives."
        Write-SubStep "=== CONTENU COMPLET DE $StderrLog ==="
        Get-Content $StderrLog -ErrorAction SilentlyContinue |
            ForEach-Object { Write-Log "  $_" }
        return $false
    }

    # ── Test HTTP reel ────────────────────────────────────────────────────────
    Write-SubStep "Test HTTP sur http://localhost:$Port ..."
    $httpOk = $false
    for ($ping = 1; $ping -le 8; $ping++) {
        Start-Sleep -Seconds 5
        try {
            $resp = Invoke-WebRequest `
                -Uri "http://localhost:$Port" `
                -TimeoutSec 5 -UseBasicParsing -ErrorAction Stop
            Write-OK "http://localhost:$Port repond ! Code HTTP : $($resp.StatusCode)"
            $httpOk = $true
            break
        } catch {
            $code = $_.Exception.Response.StatusCode.value__
            # Un code 4xx signifie que l'app tourne mais refuse la route racine — c'est OK
            if ($code -ge 400 -and $code -lt 500) {
                Write-OK "http://localhost:$Port repond (code $code) — application active."
                $httpOk = $true
                break
            }
            Write-Log "    Ping $ping/8 : pas encore de reponse ($($_.Exception.Message))"
        }
    }

    if (-not $httpOk) {
        Write-Fail "Port $Port ne repond pas apres 40s. Service demarre mais app peut avoir crashe."
        Write-SubStep "  Derniers logs stderr :"
        Get-Content $StderrLog -Tail 20 -ErrorAction SilentlyContinue |
            ForEach-Object { Write-Log "    [stderr] $_" }
    }
    return $httpOk
}

################################################################################
# DEBUT
################################################################################
Write-Log ("=" * 70)
Write-Log "  DEBUT INSTALLATION PLANMANAGEMENT"
Write-Log "  $(Get-Date -Format 'dddd dd MMMM yyyy - HH:mm:ss')"
Write-Log ("=" * 70)
Write-Log "  DB_NAME       = ${db_name}"
Write-Log "  BACKEND_PORT  = ${backend_port}"
Write-Log "  FRONTEND_PORT = ${frontend_port}"
Write-Log "  BACKEND_REPO  = ${backend_repo}"
Write-Log "  FRONTEND_REPO = ${frontend_repo}"
Write-Log ""

################################################################################
# ETAPE 1 — WinRM
################################################################################
Write-Step "1/12" "Configuration WinRM"
try {
    Write-SubStep "Activation WinRM quickconfig..."
    winrm quickconfig -quiet 2>&1 | ForEach-Object { Write-Log "    winrm: $_" }
    winrm set winrm/config/winrs        '@{MaxMemoryPerShellMB="1024"}'  2>&1 | Out-Null
    winrm set winrm/config              '@{MaxTimeoutms="1800000"}'       2>&1 | Out-Null
    winrm set winrm/config/service      '@{AllowUnencrypted="true"}'      2>&1 | Out-Null
    winrm set winrm/config/service/auth '@{Basic="true"}'                 2>&1 | Out-Null
    Write-OK "WinRM configure."
} catch { Write-Fail "WinRM warning : $_" }

################################################################################
# ETAPE 2 — Pare-feu
################################################################################
Write-Step "2/12" "Ouverture des ports Windows Firewall"
$ports = @(
    @{Port=80;   Name="HTTP"},
    @{Port=443;  Name="HTTPS"},
    @{Port=1433; Name="SQLServer"},
    @{Port=3000; Name="NextJS"},
    @{Port=3389; Name="RDP"},
    @{Port=5000; Name="AspNetCore-HTTP"},
    @{Port=5001; Name="AspNetCore-HTTPS"},
    @{Port=5985; Name="WinRM-HTTP"},
    @{Port=5986; Name="WinRM-HTTPS"}
)
foreach ($r in $ports) {
    Write-SubStep "Port $($r.Port) ($($r.Name))..."
    $res = netsh advfirewall firewall add rule `
        name="PM-$($r.Name)" dir=in action=allow `
        protocol=TCP localport=$($r.Port) 2>&1
    Write-Log "    netsh: $res"
    Write-OK "Port $($r.Port) ouvert."
}
Write-OK "Pare-feu configure."

################################################################################
# ETAPE 3 — Chocolatey
################################################################################
Write-Step "3/12" "Installation Chocolatey"
Write-SubStep "Telechargement et installation..."
try {
    Invoke-Expression ((New-Object System.Net.WebClient).DownloadString(
        'https://community.chocolatey.org/install.ps1'))
    Refresh-Path
    Write-OK "Chocolatey installe : $(choco --version 2>&1)"
} catch { Write-Fail "Erreur Chocolatey : $_" }

################################################################################
# ETAPE 4 — Git
################################################################################
Write-Step "4/12" "Installation Git"
Write-SubStep "choco install git..."
choco install git -y --no-progress 2>&1 | ForEach-Object { Write-Log "    choco: $_" }
Refresh-Path
if (Test-CommandExists "git") { Write-OK "Git : $(git --version 2>&1)" }
else { Write-Fail "Git non trouve !" }

################################################################################
# ETAPE 5 — Node.js 20 LTS
################################################################################
Write-Step "5/12" "Installation Node.js 20 LTS"
Write-SubStep "choco install nodejs v20.15.0..."
choco install nodejs --version=20.15.0 -y --no-progress 2>&1 | ForEach-Object { Write-Log "    choco: $_" }
Refresh-Path
if (Test-CommandExists "node") {
    Write-OK "Node.js : $(node --version 2>&1)"
    Write-OK "npm     : $(npm --version 2>&1)"
} else { Write-Fail "Node.js non trouve !" }

################################################################################
# ETAPE 6 — .NET SDK 8.0
################################################################################
Write-Step "6/12" "Installation .NET SDK 8.0"
Write-SubStep "choco install dotnet-sdk v8.0.300..."
choco install dotnet-sdk --version=8.0.300 -y --no-progress 2>&1 | ForEach-Object { Write-Log "    choco: $_" }
Refresh-Path
if (Test-CommandExists "dotnet") {
    Write-OK ".NET SDK : $(dotnet --version 2>&1)"
    dotnet --list-runtimes 2>&1 | ForEach-Object { Write-Log "    runtime: $_" }
} else { Write-Fail ".NET SDK non trouve !" }

################################################################################
# ETAPE 7 — NSSM
################################################################################
Write-Step "7/12" "Installation NSSM"
Write-SubStep "choco install nssm..."
choco install nssm -y --no-progress 2>&1 | ForEach-Object { Write-Log "    choco: $_" }
Refresh-Path
if (Test-CommandExists "nssm") { Write-OK "NSSM installe." }
else { Write-Fail "NSSM non trouve !" }

################################################################################
# ETAPE 8 — SQL Server 2022
################################################################################
Write-Step "8/12" "Installation SQL Server 2022 Developer Edition"

$sqlBootstrapUrl = "https://go.microsoft.com/fwlink/p/?linkid=2215158&clcid=0x409&culture=en-us&country=US"
$sqlBootstrap    = "$LogDir\SQLServer2022-Bootstrap.EXE"
$sqlMediaDir     = "$LogDir\SQLServer2022-Media"

Write-SubStep "Telechargement bootstrapper SQL Server..."
try {
    Invoke-WebRequest -Uri $sqlBootstrapUrl -OutFile $sqlBootstrap -UseBasicParsing
    Write-OK "Bootstrapper : $([math]::Round((Get-Item $sqlBootstrap).Length/1MB,2)) MB"
} catch { Write-Fail "Erreur telechargement : $_" }

Write-SubStep "Telechargement medias SQL Server (5-10 min)..."
Start-Process -FilePath $sqlBootstrap `
    -ArgumentList "/ACTION=Download","/MEDIAPATH=$sqlMediaDir","/MEDIATYPE=Core","/QUIET" `
    -Wait -NoNewWindow
Write-OK "Medias telecharges : $sqlMediaDir"

$sqlExe = Get-ChildItem -Path $sqlMediaDir -Filter "SQLServer*.exe" | Select-Object -First 1
if ($sqlExe) {
    Write-SubStep "Installation SQL Server (5-10 min)..."
    $sqlArgs = @(
        "/Q", "/ACTION=Install", "/FEATURES=SQLEngine",
        "/INSTANCENAME=MSSQLSERVER", "/SECURITYMODE=SQL",
        "/SAPWD=`"${db_password}`"",
        "/SQLSYSADMINACCOUNTS=`"BUILTIN\Administrators`"",
        "/TCPENABLED=1", "/NPENABLED=0",
        "/SQLBACKUPDIR=`"C:\SQLBackup`"",
        "/SQLUSERDBDIR=`"C:\SQLData`"",
        "/SQLUSERDBLOGDIR=`"C:\SQLData`"",
        "/IACCEPTSQLSERVERLICENSETERMS"
    )
    Start-Process -FilePath $sqlExe.FullName -ArgumentList $sqlArgs -Wait -NoNewWindow
    Write-OK "Installation SQL Server terminee."
} else {
    Write-Fail "Executable SQL Server introuvable dans $sqlMediaDir"
}

Write-SubStep "Demarrage service MSSQLSERVER..."
Start-Service -Name "MSSQLSERVER" -ErrorAction SilentlyContinue
Set-Service   -Name "MSSQLSERVER" -StartupType Automatic
Start-Sleep   -Seconds 20
$svcSQL = Get-Service -Name "MSSQLSERVER" -ErrorAction SilentlyContinue
Write-Log "    Statut MSSQLSERVER : $($svcSQL.Status)"

Write-SubStep "Activation login SA et TCP/IP..."
$initSql = @"
ALTER LOGIN [sa] WITH PASSWORD = '${db_password}',
    CHECK_POLICY = OFF, CHECK_EXPIRATION = OFF;
ALTER LOGIN [sa] ENABLE;
GO
EXEC sp_configure 'show advanced options', 1; RECONFIGURE;
EXEC sp_configure 'remote access', 1;         RECONFIGURE;
GO
"@
$initSql | Out-File "$LogDir\init_sql.sql" -Encoding UTF8
sqlcmd -S "localhost" -E -i "$LogDir\init_sql.sql" 2>&1 |
    ForEach-Object { Write-Log "    sqlcmd: $_" }

$tcpRegPath = "HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server\MSSQL16.MSSQLSERVER\MSSQLServer\SuperSocketNetLib\Tcp"
if (Test-Path $tcpRegPath) {
    Set-ItemProperty -Path $tcpRegPath -Name "Enabled" -Value 1
    Write-OK "TCP/IP active via registre."
}
Restart-Service -Name "MSSQLSERVER" -Force
Start-Sleep -Seconds 15
$svcSQL2 = Get-Service -Name "MSSQLSERVER" -ErrorAction SilentlyContinue
Write-OK "SQL Server redemarre. Statut : $($svcSQL2.Status)"

################################################################################
# ETAPE 9 — Restauration BDD
################################################################################
Write-Step "9/12" "Restauration base de donnees PlanManagementDB"

$bakFile = "$LogDir\PlanManagementDB.bak"
New-Item -ItemType Directory -Force -Path "C:\SQLData"   | Out-Null
New-Item -ItemType Directory -Force -Path "C:\SQLBackup" | Out-Null

Write-SubStep "Telechargement backup depuis GitHub..."
Write-SubStep "URL : ${bak_url}"
try {
    Invoke-WebRequest -Uri "${bak_url}" -OutFile $bakFile -UseBasicParsing -TimeoutSec 600
    Write-OK "Backup : $([math]::Round((Get-Item $bakFile).Length/1MB,2)) MB"
} catch { Write-Fail "Erreur telechargement backup : $_" }

Write-SubStep "Lecture noms logiques du backup..."
$flResult = sqlcmd -S "localhost" -U sa -P "${db_password}" `
    -Q "RESTORE FILELISTONLY FROM DISK = N'$bakFile';" -h -1 2>&1
Write-Log "    FileList: $flResult"

Write-SubStep "Restauration en cours..."
$restoreSql = @"
USE [master]; GO
IF EXISTS (SELECT 1 FROM sys.databases WHERE name = N'${db_name}')
BEGIN
    ALTER DATABASE [${db_name}] SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE [${db_name}];
END
GO
RESTORE DATABASE [${db_name}]
FROM DISK = N'$bakFile'
WITH
    MOVE N'PlanManagementDB'     TO N'C:\SQLData\PlanManagementDB.mdf',
    MOVE N'PlanManagementDB_log' TO N'C:\SQLData\PlanManagementDB_log.ldf',
    REPLACE, RECOVERY, STATS = 10;
GO
USE [${db_name}]; GO
IF NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE name = 'sa')
BEGIN
    CREATE USER [sa] FOR LOGIN [sa];
    EXEC sp_addrolemember N'db_owner', N'sa';
END
ELSE
BEGIN
    ALTER USER [sa] WITH LOGIN = [sa];
    EXEC sp_addrolemember N'db_owner', N'sa';
END
GO
"@
$restoreSql | Out-File "$LogDir\restore_db.sql" -Encoding UTF8
sqlcmd -S "localhost" -U sa -P "${db_password}" -i "$LogDir\restore_db.sql" 2>&1 |
    ForEach-Object { Write-Log "    sqlcmd: $_" }
Write-OK "Base '${db_name}' restauree."

################################################################################
# ETAPE 10 — Backend ASP.NET Core
################################################################################
Write-Step "10/12" "Clone et deploiement Backend ASP.NET Core"

$backendPath    = "$AppsDir\backend"
$backendPublish = "$AppsDir\backend-published"
$backendStderr  = "$LogDir\backend-stderr.log"

if (Test-Path $backendPath) {
    Write-SubStep "Suppression dossier backend existant..."
    Remove-Item -Recurse -Force $backendPath
}

Write-SubStep "git clone ${backend_repo} ..."
git clone ${backend_repo} $backendPath 2>&1 | ForEach-Object { Write-Log "    git: $_" }

if (-not (Test-Path $backendPath)) {
    Write-Fail "Clone backend echoue !"
} else {
    Write-OK "Clone backend OK."
    Write-SubStep "Contenu clone :"
    Get-ChildItem $backendPath | ForEach-Object { Write-Log "    $($_.Name)" }

    # Connection string
    $connStr = "Server=localhost,1433;Database=${db_name};User Id=sa;" +
               "Password=${db_password};TrustServerCertificate=True;MultipleActiveResultSets=true;"
    Write-SubStep "Connection string : $connStr"

    Get-ChildItem -Path $backendPath -Recurse `
        -Include "appsettings.json","appsettings.Production.json" |
    ForEach-Object {
        Write-SubStep "Mise a jour connexion dans : $($_.FullName)"
        $json = Get-Content $_.FullName -Raw | ConvertFrom-Json -ErrorAction SilentlyContinue
        if ($json -and $json.ConnectionStrings) {
            $key = ($json.ConnectionStrings.PSObject.Properties | Select-Object -First 1).Name
            if ($key) { $json.ConnectionStrings.$key = $connStr }
            $json | ConvertTo-Json -Depth 10 | Set-Content $_.FullName
            Write-OK "  Cle '$key' mise a jour."
        } else {
            $raw = Get-Content $_.FullName -Raw
            $raw = $raw -replace '"(Server|Data Source)=[^"]*"', "`"$connStr`""
            Set-Content $_.FullName -Value $raw
            Write-OK "  Regex fallback applique."
        }
    }

    Set-Location $backendPath
    Write-SubStep "dotnet restore..."
    dotnet restore 2>&1 | ForEach-Object { Write-Log "    restore: $_" }

    Write-SubStep "dotnet publish -c Release..."
    dotnet publish -c Release -o $backendPublish 2>&1 | ForEach-Object { Write-Log "    publish: $_" }

    Write-SubStep "Fichiers publies dans $backendPublish :"
    Get-ChildItem $backendPublish | Select-Object -First 20 |
        ForEach-Object { Write-Log "    $($_.Name)" }

    $backendExe = Get-ChildItem $backendPublish -Filter "*.exe" |
        Where-Object { $_.Name -notmatch "\.Views\." } | Select-Object -First 1

    if ($backendExe) {
        Write-OK "Executable : $($backendExe.FullName)"

        [System.Environment]::SetEnvironmentVariable("ASPNETCORE_URLS",        "http://0.0.0.0:${backend_port}", "Machine")
        [System.Environment]::SetEnvironmentVariable("ASPNETCORE_ENVIRONMENT", "Production",                     "Machine")

        Write-SubStep "Creation service Windows PlanManagementAPI..."
        nssm remove PlanManagementAPI confirm 2>&1 | Out-Null
        nssm install PlanManagementAPI "$($backendExe.FullName)"
        nssm set PlanManagementAPI AppDirectory           $backendPublish
        nssm set PlanManagementAPI AppEnvironmentExtra `
            "ASPNETCORE_URLS=http://0.0.0.0:${backend_port}" `
            "ASPNETCORE_ENVIRONMENT=Production" `
            "ConnectionStrings__DefaultConnection=$connStr"
        nssm set PlanManagementAPI Start     SERVICE_AUTO_START
        nssm set PlanManagementAPI AppStdout "$LogDir\backend-stdout.log"
        nssm set PlanManagementAPI AppStderr $backendStderr
        Write-OK "Service PlanManagementAPI configure."

        # ── Demarrage avec retry + test HTTP reel ────────────────────────────
        $backendOk = Start-ServiceWithRetry `
            -ServiceName "PlanManagementAPI" `
            -Port        "${backend_port}" `
            -StderrLog   $backendStderr

        if ($backendOk) {
            Write-OK "BACKEND OPERATIONNEL sur http://localhost:${backend_port}"
        } else {
            Write-Fail "BACKEND EN ECHEC — consulter $backendStderr"
        }
    } else {
        Write-Fail "Aucun exe trouve dans $backendPublish"
    }
}

################################################################################
# ETAPE 11 — Frontend Next.js
################################################################################
Write-Step "11/12" "Clone et deploiement Frontend Next.js"

$frontendPath   = "$AppsDir\frontend"
$frontendStderr = "$LogDir\frontend-stderr.log"

if (Test-Path $frontendPath) {
    Write-SubStep "Suppression dossier frontend existant..."
    Remove-Item -Recurse -Force $frontendPath
}

Write-SubStep "git clone ${frontend_repo} ..."
git clone ${frontend_repo} $frontendPath 2>&1 | ForEach-Object { Write-Log "    git: $_" }

if (-not (Test-Path $frontendPath)) {
    Write-Fail "Clone frontend echoue !"
} else {
    Write-OK "Clone frontend OK."
    Write-SubStep "Contenu clone :"
    Get-ChildItem $frontendPath | ForEach-Object { Write-Log "    $($_.Name)" }

    # IP publique
    Write-SubStep "Recuperation IP publique AWS..."
    try {
        $publicIp = (Invoke-RestMethod `
            -Uri "http://169.254.169.254/latest/meta-data/public-ipv4" -TimeoutSec 10)
        Write-OK "IP publique : $publicIp"
    } catch {
        $publicIp = "localhost"
        Write-Fail "IP indisponible, fallback localhost"
    }

    # Fichiers .env
    Write-SubStep "Creation fichiers .env..."
    $envContent = @"
NEXT_PUBLIC_API_URL=http://$($publicIp):${backend_port}
NEXT_PUBLIC_APP_URL=http://$($publicIp):${frontend_port}
PORT=${frontend_port}
NODE_ENV=production
"@
    Set-Content "$frontendPath\.env"            -Value $envContent
    Set-Content "$frontendPath\.env.local"      -Value $envContent
    Set-Content "$frontendPath\.env.production" -Value $envContent
    Write-OK ".env crees : NEXT_PUBLIC_API_URL=http://$($publicIp):${backend_port}"

    Set-Location $frontendPath
    Write-SubStep "npm install --legacy-peer-deps (3-5 min)..."
    npm install --legacy-peer-deps 2>&1 | ForEach-Object { Write-Log "    npm: $_" }

    if (Test-Path "$frontendPath\node_modules") {
        $count = (Get-ChildItem "$frontendPath\node_modules" -Directory).Count
        Write-OK "node_modules OK ($count packages)"
    } else {
        Write-Fail "node_modules absent apres npm install !"
    }

    Write-SubStep "npm run build (compilation Next.js)..."
    $env:NODE_ENV = "production"
    npm run build 2>&1 | ForEach-Object { Write-Log "    build: $_" }

    if (Test-Path "$frontendPath\.next") {
        Write-OK "Build Next.js reussi — dossier .next present."
    } else {
        Write-Fail "Dossier .next absent — build a echoue !"
    }

    # Service NSSM Next.js
    $nodeExe = (Get-Command node -ErrorAction SilentlyContinue).Source
    $nextJs  = "$frontendPath\node_modules\next\dist\bin\next"
    if (-not (Test-Path $nextJs)) {
        $nextJs = "$frontendPath\node_modules\.bin\next.cmd"
    }
    Write-SubStep "Node exe  : $nodeExe"
    Write-SubStep "Next.js   : $nextJs"

    Write-SubStep "Creation service Windows PlanManagementFrontend..."
    nssm remove PlanManagementFrontend confirm 2>&1 | Out-Null
    nssm install PlanManagementFrontend $nodeExe
    nssm set PlanManagementFrontend AppParameters `
        "$frontendPath\node_modules\next\dist\bin\next start -p ${frontend_port} -H 0.0.0.0"
    nssm set PlanManagementFrontend AppDirectory $frontendPath
    nssm set PlanManagementFrontend AppEnvironmentExtra `
        "NODE_ENV=production" `
        "PORT=${frontend_port}" `
        "NEXT_PUBLIC_API_URL=http://$($publicIp):${backend_port}"
    nssm set PlanManagementFrontend Start     SERVICE_AUTO_START
    nssm set PlanManagementFrontend AppStdout "$LogDir\frontend-stdout.log"
    nssm set PlanManagementFrontend AppStderr $frontendStderr
    Write-OK "Service PlanManagementFrontend configure."

    # ── Demarrage avec retry + test HTTP reel ────────────────────────────────
    $frontendOk = Start-ServiceWithRetry `
        -ServiceName "PlanManagementFrontend" `
        -Port        "${frontend_port}" `
        -StderrLog   $frontendStderr

    if ($frontendOk) {
        Write-OK "FRONTEND OPERATIONNEL sur http://localhost:${frontend_port}"
    } else {
        Write-Fail "FRONTEND EN ECHEC — consulter $frontendStderr"
    }
}

################################################################################
# ETAPE 12 — Rapport final
################################################################################
Write-Step "12/12" "Rapport final"

# Etat services
Write-SubStep "Etat services PlanManagement :"
Get-Service -Name "PlanManagement*" -ErrorAction SilentlyContinue |
    ForEach-Object { Write-Log "    $($_.Name) : $($_.Status)" }

# Ports en ecoute
Write-SubStep "Ports en ecoute :"
netstat -an 2>&1 | Select-String "3000|5000|1433" |
    ForEach-Object { Write-Log "    $_" }

# IP finale
try {
    $finalIp = (Invoke-RestMethod `
        -Uri "http://169.254.169.254/latest/meta-data/public-ipv4" -TimeoutSec 5)
} catch { $finalIp = "VERIFIER_AWS_CONSOLE" }

# Fichier bureau
$desktopPath = [System.Environment]::GetFolderPath("CommonDesktopDirectory")
@"
╔══════════════════════════════════════════════════════════════╗
║       PLANMANAGEMENT - Informations de connexion             ║
╚══════════════════════════════════════════════════════════════╝

DATE : $(Get-Date -Format "dd/MM/yyyy HH:mm")

URLS
  Frontend  : http://$($finalIp):${frontend_port}
  Backend   : http://$($finalIp):${backend_port}

SQL SERVER
  Serveur   : $($finalIp),1433
  Base      : ${db_name}
  Login     : sa
  Password  : ${db_password}

RDP
  IP        : $finalIp  |  Port : 3389  |  User : Administrator

SERVICES
  Get-Service PlanManagement*
  Restart-Service PlanManagementFrontend
  Restart-Service PlanManagementAPI

LOGS
  C:\deployment\install.log
  C:\deployment\backend-stderr.log
  C:\deployment\frontend-stderr.log

DEBUG
  Get-Content C:\deployment\install.log -Tail 50
  Get-Content C:\deployment\backend-stderr.log -Tail 30
  Get-Content C:\deployment\frontend-stderr.log -Tail 30
  netstat -an | findstr "3000 5000 1433"
"@ | Set-Content "$desktopPath\PlanManagement_Info.txt" -Encoding UTF8

Write-Log ""
Write-Log ("=" * 70)
Write-Log "  INSTALLATION TERMINEE !"
Write-Log ("=" * 70)
Write-Log "  Frontend  : http://$($finalIp):${frontend_port}"
Write-Log "  Backend   : http://$($finalIp):${backend_port}"
Write-Log "  SQL Server: $($finalIp),1433 | ${db_name} | sa"
Write-Log ("=" * 70)

</powershell>
<persist>true</persist>
