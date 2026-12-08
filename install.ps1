# Creates and configures the Pablito Reborn instance in XMCL 0.75.0 or newer.
param(
    [string]$PackUrl = 'https://raw.githubusercontent.com/pablito-craft/pablito-reborn/main/pack.toml',
    [string]$InstanceName = 'Pablito Reborn',
    [string]$DataDir,
    [string]$XmclExe
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName System.Net.Http

$JavaMajor = 21
$MojangVendor = 'net.minecraft.java'
$BootstrapUrl = 'https://github.com/packwiz/packwiz-installer-bootstrap/releases/latest/download/packwiz-installer-bootstrap.jar'
$InstallerUrl = 'https://github.com/packwiz/packwiz-installer/releases/latest/download/packwiz-installer.jar'
$Utf8 = New-Object System.Text.UTF8Encoding($false)

function Write-Step([string]$Message) { Write-Host "==> $Message" -ForegroundColor Cyan }

function Read-Json([string]$Path) {
    [IO.File]::ReadAllText($Path, $Utf8) | ConvertFrom-Json
}

function Write-Json([string]$Path, $Value) {
    # XMCL cannot parse a byte order mark
    [IO.File]::WriteAllText($Path, ($Value | ConvertTo-Json -Depth 64), $Utf8)
}

function Read-Setting {
    # XMCL only creates setting.json after the first setting change
    if (Test-Path $script:settingFile) { Read-Json $script:settingFile } else { New-Object psobject }
}

function Set-Property($Object, [string]$Name, $Value) {
    $Object | Add-Member -NotePropertyName $Name -NotePropertyValue $Value -Force
}

function Find-DataDir {
    $candidates = @()
    if ($env:APPDATA) { $candidates += Join-Path $env:APPDATA 'xmcl' }
    if ($env:LOCALAPPDATA) {
        $packages = Join-Path $env:LOCALAPPDATA 'Packages'
        $candidates += Get-ChildItem $packages -Directory -ErrorAction SilentlyContinue |
            ForEach-Object { Join-Path $_.FullName 'LocalCache\Roaming\xmcl' }
    }
    $candidates |
        Where-Object { Test-Path (Join-Path $_ 'root') } |
        Sort-Object { (Get-Item (Join-Path $_ 'root')).LastWriteTime } -Descending |
        Select-Object -First 1
}

function Get-XmclProcess {
    Get-Process -Name 'xmcl' -ErrorAction SilentlyContinue |
        Where-Object { -not $script:XmclExe -or $_.Path -eq $script:XmclExe }
}

function Stop-Xmcl {
    Get-XmclProcess | Where-Object { $_.MainWindowHandle -ne 0 } | ForEach-Object { [void]$_.CloseMainWindow() }
    for ($i = 0; $i -lt 10 -and (Get-XmclProcess); $i++) { Start-Sleep -Seconds 1 }
    Get-XmclProcess | Stop-Process -Force -ErrorAction SilentlyContinue
    for ($i = 0; $i -lt 20 -and (Get-XmclProcess); $i++) { Start-Sleep -Seconds 1 }
    if (Get-XmclProcess) { throw 'Não consegui fechar o XMCL. Feche manualmente e rode o script de novo.' }
}

function Start-Xmcl {
    Remove-Item $script:EndpointFile -Force -ErrorAction SilentlyContinue
    if ($script:XmclExe -like '*\WindowsApps\*') {
        $app = Get-StartApps | Where-Object { $_.Name -match 'XMCL|X Minecraft' } | Select-Object -First 1
        if (-not $app) { throw 'Não encontrei o XMCL no menu Iniciar. Abra o XMCL e rode o script de novo.' }
        Start-Process "shell:AppsFolder\$($app.AppID)"
    }
    else {
        Start-Process -FilePath $script:XmclExe
    }
}

function Send-Mcp($Body) {
    $request = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::Post, $script:McpUrl)
    [void]$request.Headers.TryAddWithoutValidation('Accept', 'application/json, text/event-stream')
    if ($script:McpSession) { [void]$request.Headers.TryAddWithoutValidation('Mcp-Session-Id', $script:McpSession) }
    $json = $Body | ConvertTo-Json -Depth 20 -Compress
    $request.Content = New-Object System.Net.Http.StringContent($json, $Utf8, 'application/json')
    $response = $script:Http.SendAsync($request).GetAwaiter().GetResult()
    $text = $Utf8.GetString($response.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult())
    if (-not $response.IsSuccessStatusCode) { throw "XMCL respondeu $([int]$response.StatusCode): $text" }
    $values = $null
    if ($response.Headers.TryGetValues('Mcp-Session-Id', [ref]$values)) { $script:McpSession = @($values)[0] }
    if ($text -match '(?m)^data:') {
        $text = ($text -split "`r?`n" | Where-Object { $_ -like 'data:*' } | ForEach-Object { $_.Substring(5) }) -join ''
    }
    if ($text) { $text | ConvertFrom-Json }
}

function Connect-Mcp {
    for ($i = 0; $i -lt 90; $i++) {
        if (Test-Path $script:EndpointFile) {
            try {
                $script:McpUrl = [IO.File]::ReadAllText($script:EndpointFile).Trim()
                $script:McpSession = $null
                [void](Send-Mcp @{ jsonrpc = '2.0'; id = 1; method = 'initialize'; params = @{
                            protocolVersion = '2025-06-18'; capabilities = @{}
                            clientInfo = @{ name = 'pablito-reborn-installer'; version = '1' } } })
                [void](Send-Mcp @{ jsonrpc = '2.0'; method = 'notifications/initialized' })
                return
            }
            catch { Start-Sleep -Seconds 1 }
        }
        Start-Sleep -Seconds 1
    }
    throw 'O XMCL não respondeu. Confira se a versão é 0.75.0 ou mais nova.'
}

function Invoke-Tool([string]$Name, [hashtable]$Arguments = @{}) {
    $response = Send-Mcp @{ jsonrpc = '2.0'; id = 2; method = 'tools/call'; params = @{ name = $Name; arguments = $Arguments } }
    if ($response.error) { throw "$Name falhou: $($response.error.message)" }
    $result = $response.result.content[0].text | ConvertFrom-Json
    if (-not $result.ok) { throw "$Name falhou: $($result.error.message)" }
    $result.data
}

function Wait-XmclTask([string]$TaskId) {
    $deadline = (Get-Date).AddMinutes(40)
    while ((Get-Date) -lt $deadline) {
        $task = Invoke-Tool 'task_status' @{ taskId = $TaskId }
        if ($task.state -ne 'running') {
            Write-Host ''
            if ($task.state -ne 'succeeded') { throw "A instalação falhou: $($task.error.message)" }
            return
        }
        Write-Host '.' -NoNewline
        Start-Sleep -Seconds 3
    }
    throw 'A instalação passou de 40 minutos.'
}

function Find-ManagedJava {
    # XMCL writes java.json lazily, so also look at the runtimes it downloaded
    $root = [IO.File]::ReadAllText((Join-Path $script:DataDir 'root'), $Utf8).Trim()
    $executable = if ($env:OS -eq 'Windows_NT') { 'java.exe' } else { 'java' }
    Get-ChildItem -LiteralPath (Join-Path $root 'jre') -Directory -ErrorAction SilentlyContinue | ForEach-Object {
        $release = Join-Path $_.FullName 'release'
        $java = Join-Path (Join-Path $_.FullName 'bin') $executable
        if ((Test-Path -LiteralPath $release) -and (Test-Path -LiteralPath $java) -and
            (Select-String -LiteralPath $release -Pattern "^JAVA_VERSION=`"$JavaMajor[.`"]" -Quiet)) { $java }
    } | Select-Object -First 1
}

function Find-Java {
    $managed = Find-ManagedJava
    if ($managed) { return $managed }
    $file = Join-Path $script:DataDir 'java.json'
    if (-not (Test-Path $file)) { return }
    $found = (Read-Json $file).all |
        Where-Object { $_.majorVersion -eq $JavaMajor -and (Test-Path -LiteralPath $_.path) } |
        Select-Object -First 1
    if ($found) { $found.path -replace 'javaw(\.exe)?$', 'java$1' }
}

if (-not $DataDir) { $DataDir = Find-DataDir }
if (-not $DataDir -or -not (Test-Path (Join-Path $DataDir 'root'))) {
    throw 'Não encontrei os dados do XMCL. Abra o XMCL, conclua a configuração inicial e rode o script de novo.'
}
$EndpointFile = Join-Path (Join-Path $DataDir 'agent-control') 'endpoint'
$settingFile = Join-Path $DataDir 'setting.json'

if (-not $XmclExe) {
    $XmclExe = Get-XmclProcess | Where-Object { $_.Path } | Select-Object -First 1 -ExpandProperty Path
    if (-not $XmclExe) { throw 'Abra o XMCL e rode o script de novo.' }
}

Write-Step 'Lendo as versões do modpack'
$web = New-Object System.Net.WebClient
$web.Encoding = $Utf8
$packToml = $web.DownloadString($PackUrl)
$minecraft = [regex]::Match($packToml, '(?m)^minecraft\s*=\s*"([^"]+)"').Groups[1].Value
$neoForge = [regex]::Match($packToml, '(?m)^neoforge\s*=\s*"([^"]+)"').Groups[1].Value
if (-not $minecraft -or -not $neoForge) { throw "O arquivo $PackUrl não informa as versões." }
Write-Host "Minecraft $minecraft, NeoForge $neoForge"
$description = [regex]::Unescape([regex]::Match($packToml, '(?m)^description\s*=\s*"((?:[^"\\]|\\.)*)"').Groups[1].Value)

$setting = Read-Setting
$originalVendor = $setting.globalPreferredJavaVendor
if (-not $originalVendor) { $originalVendor = 'default' }
$agentWasDisabled = $setting.agentControlEnabled -eq $false
$needsJava = -not (Find-Java)

$Http = New-Object System.Net.Http.HttpClient
$instancePath = $null
$java = $null

try {
    if ($needsJava -or $agentWasDisabled -or -not (Test-Path $EndpointFile)) {
        Write-Step 'Reiniciando o XMCL para preparar a instalação'
        Stop-Xmcl
        $setting = Read-Setting
        Set-Property $setting 'agentControlEnabled' $true
        if ($needsJava) {
            Write-Host "Java $JavaMajor não encontrado: o XMCL vai baixar o da Mojang."
            Set-Property $setting 'globalPreferredJavaVendor' $MojangVendor
        }
        Write-Json $settingFile $setting
        Start-Xmcl
    }
    Connect-Mcp

    Write-Step "Criando a instância $InstanceName"
    $existing = @((Invoke-Tool 'instances_list').instances) | Where-Object { $_.name -eq $InstanceName } | Select-Object -First 1
    if ($existing) {
        if ($existing.minecraft -ne $minecraft -or $existing.neoForged -ne $neoForge) {
            throw "Já existe uma instância '$InstanceName' com outras versões. Renomeie ou apague e rode de novo."
        }
        Write-Host 'A instância já existe; vou reaproveitar.'
        $instancePath = $existing.id
    }
    else {
        $instancePath = (Invoke-Tool 'instances_create' @{ name = $InstanceName; minecraft = $minecraft; neoForged = $neoForge }).id
    }

    Write-Step 'Instalando Minecraft, NeoForge e Java (pode demorar)'
    Wait-XmclTask (Invoke-Tool 'runtime_install' @{ instanceId = $instancePath }).taskId

    for ($i = 0; $i -lt 30 -and -not $java; $i++) {
        $java = Find-Java
        if (-not $java) { Start-Sleep -Seconds 1 }
    }
    if (-not $java) { throw "O XMCL não registrou o Java $JavaMajor. Instale em Configurações > Java e rode de novo." }
    Write-Host "Java: $java"

    Write-Step 'Baixando o atualizador do modpack'
    (New-Object System.Net.WebClient).DownloadFile($BootstrapUrl, (Join-Path $instancePath 'packwiz-installer-bootstrap.jar'))
    (New-Object System.Net.WebClient).DownloadFile($InstallerUrl, (Join-Path $instancePath 'packwiz-installer.jar'))
    try { (New-Object System.Net.WebClient).DownloadFile(($PackUrl -replace '[^/]+$', 'icon.png'), (Join-Path $instancePath 'icon.png')) }
    catch { Write-Host 'O modpack não tem ícone.' }
}
finally {
    # instance.json and setting.json are only safe to edit while XMCL is closed
    Write-Step 'Gravando a configuração e reabrindo o XMCL'
    Stop-Xmcl
    $setting = Read-Setting
    Set-Property $setting 'globalPreferredJavaVendor' $originalVendor
    if ($agentWasDisabled) { Set-Property $setting 'agentControlEnabled' $false }
    Write-Json $settingFile $setting

    if ($java -and $instancePath -and (Test-Path -LiteralPath (Join-Path $instancePath 'packwiz-installer.jar'))) {
        $instanceFile = Join-Path $instancePath 'instance.json'
        $instance = Read-Json $instanceFile
        Set-Property $instance 'java' $java
        Set-Property $instance 'preExecuteCommand' "`"$java`" -jar packwiz-installer-bootstrap.jar --bootstrap-no-update $PackUrl"
        if ($description) { Set-Property $instance 'description' $description }
        $icon = Join-Path $instancePath 'icon.png'
        # WebClient leaves an empty file behind when a download fails
        if ((Test-Path -LiteralPath $icon) -and (Get-Item -LiteralPath $icon).Length) { Set-Property $instance 'icon' 'icon.png' }
        Write-Json $instanceFile $instance
    }
    Start-Xmcl
}

Write-Host ''
Write-Host "Pronto! Abra a instância '$InstanceName' e clique em jogar." -ForegroundColor Green
Write-Host 'Na primeira vez os mods são baixados antes de o jogo abrir.'
