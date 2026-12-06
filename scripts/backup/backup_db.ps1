# Backup diario de la base de Supabase (SAO 2026).
# Usa "supabase db dump" (pg_dump embebido en el CLI, corre en un contenedor Docker).
# Solo LEE datos de Supabase; no escribe ni modifica nada en el proyecto remoto.

$ErrorActionPreference = "Stop"

# Asegura que docker.exe encuentre sus credential helpers (docker-credential-desktop.exe, etc.)
# sin depender de que el proceso que lanzó este script tenga el PATH actualizado.
$env:PATH = "C:\Program Files\Docker\Docker\resources\bin;$env:PATH"

$envFile = Join-Path $PSScriptRoot ".env.local"
if (-not (Test-Path $envFile)) {
    throw "Falta $envFile. Copiá .env.local.example y completá SUPABASE_DB_URL."
}

Get-Content $envFile | ForEach-Object {
    if ($_ -match '^\s*#' -or $_ -match '^\s*$') { return }
    $key, $value = $_ -split '=', 2
    [Environment]::SetEnvironmentVariable($key.Trim(), $value.Trim(), "Process")
}

if (-not $env:SUPABASE_DB_URL) {
    throw "SUPABASE_DB_URL no está definida en $envFile"
}

$backupRoot = "C:\Backups\SAO2026"
$dailyDir = Join-Path $backupRoot "daily"
$monthlyDir = Join-Path $backupRoot "monthly"
New-Item -ItemType Directory -Force -Path $dailyDir, $monthlyDir | Out-Null

$dockerCli = "C:\Program Files\Docker\Docker\resources\bin\docker.exe"
$supabaseCli = "C:\Users\Daniel\bin\supabase.exe"

# Red de seguridad: la tarea tiene varios disparadores (03:00, al iniciar sesión, mediodía...).
# Si ya hay un backup válido de hoy (> 1 MB) sale sin tocar Docker. -Force lo ignora.
$todayKey = Get-Date -Format "yyyy-MM-dd"
$existing = Get-ChildItem -Path $dailyDir -Filter "sao2026_${todayKey}_??????.sql" -ErrorAction SilentlyContinue |
    Where-Object { $_.Length -gt 1MB }
if ($existing -and ($args -notcontains "-Force")) {
    Write-Host "Ya existe backup de hoy ($($existing[0].Name)). Nada que hacer."
    exit 0
}

# Devuelve $true si tuvo que abrir Docker Desktop (para cerrarlo al terminar).
function Wait-ForDocker {
    $dockerExe = "C:\Program Files\Docker\Docker\Docker Desktop.exe"
    $maxWaitSeconds = 300
    $elapsed = 0
    $started = $false
    while ($true) {
        # Con $ErrorActionPreference="Stop", el stderr de "docker info" (motor apagado) se vuelve
        # una excepción en PS 5.1 y mataba el script antes de abrir Docker. Se tolera acá.
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        try { & $dockerCli info *> $null } catch { }
        $dockerOk = ($LASTEXITCODE -eq 0)
        $ErrorActionPreference = $prevEap
        if ($dockerOk) { return $started }
        if ($elapsed -eq 0 -and (Test-Path $dockerExe)) {
            Start-Process -FilePath $dockerExe | Out-Null
            $started = $true
        }
        if ($elapsed -ge $maxWaitSeconds) {
            throw "Docker Desktop no respondió después de $maxWaitSeconds segundos."
        }
        Start-Sleep -Seconds 5
        $elapsed += 5
    }
}

# Cierra Docker Desktop y apaga WSL para liberar CPU/RAM. Solo se usa si el script lo abrió.
function Stop-DockerDesktop {
    Write-Host "Cerrando Docker Desktop (lo abrió este script)..."
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try { & $dockerCli desktop stop *> $null } catch { }
    $ErrorActionPreference = $prevEap
    Start-Sleep -Seconds 5
    Get-Process -Name "Docker Desktop", "com.docker.backend", "com.docker.build" -ErrorAction SilentlyContinue |
        Stop-Process -Force -ErrorAction SilentlyContinue
    try { wsl --shutdown *> $null } catch { }
}

Write-Host "Verificando que Docker esté disponible..."
$dockerStartedByScript = Wait-ForDocker

try {

$timestamp = Get-Date -Format "yyyy-MM-dd_HHmmss"
$schemaFile = Join-Path $dailyDir "sao2026_${timestamp}_schema.sql"
$dataFile = Join-Path $dailyDir "sao2026_${timestamp}_data.sql"
$dumpFile = Join-Path $dailyDir "sao2026_$timestamp.sql"

# "supabase db dump" sin --data-only trae SOLO el schema. Para un backup completo
# hacen falta los dos dumps (schema + data), concatenados en un solo archivo restaurable.
# Hasta 3 intentos por dump (cortes transitorios de red contra el pooler).
function Invoke-DumpWithRetry($label, [string[]]$dumpArgs) {
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        Write-Host "Generando dump de $label (intento $attempt/3)..."
        & $supabaseCli db dump --db-url $env:SUPABASE_DB_URL @dumpArgs
        if ($LASTEXITCODE -eq 0) { return }
        Start-Sleep -Seconds (30 * $attempt)
    }
    throw "supabase db dump ($label) falló tras 3 intentos"
}

Invoke-DumpWithRetry "schema" @("-f", $schemaFile)
Invoke-DumpWithRetry "datos" @("--data-only", "--use-copy", "-f", $dataFile)

Get-Content $schemaFile, $dataFile | Set-Content $dumpFile
Remove-Item $schemaFile, $dataFile
Write-Host "Backup generado correctamente: $dumpFile"
}
finally {
    # Docker solo hace falta para el dump; si lo abrimos nosotros, lo cerramos (aun si falló).
    if ($dockerStartedByScript) { Stop-DockerDesktop }
}

# Rotación: conserva los últimos 14 dumps diarios. Los más viejos se archivan
# como mensual (1 por mes) antes de borrarse, o se borran si ya hay uno de ese mes.
$cutoff = (Get-Date).AddDays(-14)
$oldDumps = Get-ChildItem -Path $dailyDir -Filter "sao2026_*.sql" | Where-Object { $_.CreationTime -lt $cutoff } | Sort-Object CreationTime

foreach ($dump in $oldDumps) {
    $monthKey = $dump.CreationTime.ToString("yyyy-MM")
    $monthlyTarget = Join-Path $monthlyDir "sao2026_$monthKey.sql"
    if (-not (Test-Path $monthlyTarget)) {
        Move-Item -Path $dump.FullName -Destination $monthlyTarget
        Write-Host "Archivado como mensual: $monthlyTarget"
    } else {
        Remove-Item -Path $dump.FullName
        Write-Host "Eliminado dump diario viejo: $($dump.Name)"
    }
}

Write-Host "Listo."
