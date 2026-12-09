param(
    [ValidateSet('Install', 'Watch', 'Once', 'Uninstall')]
    [string]$Mode = 'Install',
    [string]$TargetFiles = ''
)

$ErrorActionPreference = 'Stop'
$repoUrl = 'https://raw.githubusercontent.com/Bor-domena/Golden/main/goldrepeat_command.txt'
$taskName = 'Gold Repeat command sync'
$dataRoot = Join-Path $env:LOCALAPPDATA 'GoldRepeat'
$logPath = Join-Path $dataRoot 'sync.log'

New-Item -ItemType Directory -Force -Path $dataRoot | Out-Null
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

function Write-Log([string]$Message) {
    $stamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    Add-Content -LiteralPath $logPath -Value "$stamp $Message" -Encoding UTF8
}

function Get-ParsedConfig([string]$Text) {
    $map = @{}
    foreach ($line in ($Text -split "`r?`n")) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        if ($line -notmatch '^([^=]+)=(.*)$') { throw "Neplatny radek konfigurace: $line" }
        $map[$Matches[1].Trim()] = $Matches[2].Trim()
    }
    foreach ($key in @('VERSION', 'ID', 'MASTER', 'SYMBOL')) {
        if (-not $map.ContainsKey($key)) { throw "V souboru chybi $key." }
    }
    if ($map['VERSION'] -ne '3') { throw "Nepodporovana verze prikazu: $($map['VERSION'])." }
    if ($map['ID'] -notmatch '^\d+$') { throw 'ID musi byt cele cislo.' }
    if ($map['MASTER'] -notin @('0', '1')) { throw 'MASTER musi byt 0 nebo 1.' }
    if ($map['SYMBOL'] -ne 'GOLD#') { throw 'Povoleny symbol je pouze GOLD#.' }

    for ($i = 1; $i -le 10; $i++) {
        $key = "R$i"
        if (-not $map.ContainsKey($key)) { throw "V souboru chybi $key." }
        if ($map[$key] -notmatch '^([01]),([0-9]+(?:\.[0-9]+)?),([0-9]+(?:\.[0-9]+)?),([0-9]+(?:\.[0-9]+)?)$') {
            throw "Neplatne nastaveni $key."
        }
        $enabled = $Matches[1]
        $buy = [double]::Parse($Matches[2], [System.Globalization.CultureInfo]::InvariantCulture)
        $sell = [double]::Parse($Matches[3], [System.Globalization.CultureInfo]::InvariantCulture)
        $lot = [double]::Parse($Matches[4], [System.Globalization.CultureInfo]::InvariantCulture)
        if ($lot -le 0 -or $lot -gt 1) { throw "Objem v $key musi byt vetsi nez 0 a nejvyse 1 lot." }
        if ($enabled -eq '1' -and ($buy -le 0 -or $sell -le $buy)) { throw "$key je zapnuty, ale prodejni cena musi byt vyssi nez nakupni." }
    }
    return $map
}

function Get-RemoteConfig {
    $uri = $repoUrl + '?refresh=' + [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $response = Invoke-WebRequest -Uri $uri -UseBasicParsing -Headers @{ 'Cache-Control' = 'no-cache' }
    $text = $response.Content.TrimStart([char]0xFEFF).TrimEnd() + "`r`n"
    $map = Get-ParsedConfig $text
    return @{ Text = $text; Map = $map }
}

function Get-SelectedFilesFolder {
    if ($TargetFiles -and (Test-Path -LiteralPath $TargetFiles -PathType Container)) {
        return (Resolve-Path -LiteralPath $TargetFiles).Path
    }

    $root = Join-Path $env:APPDATA 'MetaQuotes\Terminal'
    $choices = @()
    if (Test-Path -LiteralPath $root) {
        foreach ($terminal in (Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue)) {
            $files = Join-Path $terminal.FullName 'MQL4\Files'
            if (Test-Path -LiteralPath $files -PathType Container) {
                $choices += [pscustomobject]@{ Label = "MT4 data folder $($terminal.Name) - MQL4\Files"; Path = $files }
            }
        }
    }
    $common = Join-Path $root 'Common\Files'
    if (Test-Path -LiteralPath $common -PathType Container) {
        $choices += [pscustomobject]@{ Label = 'Spolecna slozka MT4 - Common\Files'; Path = $common }
    }

    if ($choices.Count -gt 0) {
        Write-Host 'Vyber slozku, ze ktere EA cte goldrepeat_command.txt:' -ForegroundColor Cyan
        for ($i = 0; $i -lt $choices.Count; $i++) {
            Write-Host ("{0}. {1}" -f ($i + 1), $choices[$i].Label)
            Write-Host ("   {0}" -f $choices[$i].Path)
        }
        Write-Host 'Pokud si nejsi jisty, v MT4 pouzij Soubor > Otevrit datovou slozku a vyber odpovidajici MQL4\Files.'
        $answer = Read-Host 'Zadej cislo slozky'
        $number = 0
        if ([int]::TryParse($answer, [ref]$number) -and $number -ge 1 -and $number -le $choices.Count) {
            return $choices[$number - 1].Path
        }
        throw 'Nebyla vybrana platna slozka.'
    }

    $manual = Read-Host 'Zadej uplnou cestu k MT4 MQL4\Files (z MT4: Soubor > Otevrit datovou slozku)'
    if (-not (Test-Path -LiteralPath $manual -PathType Container)) { throw 'Zadana slozka neexistuje.' }
    return (Resolve-Path -LiteralPath $manual).Path
}

function Write-Config([string]$Folder, [string]$Text, [hashtable]$RemoteMap) {
    $destination = Join-Path $Folder 'goldrepeat_command.txt'
    $remoteId = [int]$RemoteMap['ID']
    if (Test-Path -LiteralPath $destination) {
        $localText = [IO.File]::ReadAllText($destination)
        try { $localMap = Get-ParsedConfig $localText } catch { $localMap = @{} }
        if ($localMap.ContainsKey('ID')) {
            $localId = [int]$localMap['ID']
            if ($remoteId -lt $localId) { Write-Log "Preskoceno: vzdaleny ID $remoteId je starsi nez lokalni ID $localId."; return }
            if ($remoteId -eq $localId -and $localText.Trim() -ne $Text.Trim()) {
                Write-Log "Preskoceno: obsah se lisi, ale ID zustalo $remoteId. Zvys ID pri zmene nastaveni."; return
            }
        }
        if ($localText.Trim() -eq $Text.Trim()) { return }
    }

    $temp = Join-Path $Folder ('goldrepeat_command.txt.' + [guid]::NewGuid().ToString('N') + '.tmp')
    $utf8 = [System.Text.UTF8Encoding]::new($false)
    [IO.File]::WriteAllText($temp, $Text, $utf8)
    if (Test-Path -LiteralPath $destination) {
        $backup = $destination + '.bak.' + (Get-Date -Format 'yyyyMMdd-HHmmss')
        [IO.File]::Replace($temp, $destination, $backup)
        Write-Log "Aktualizovano ID $remoteId; zaloha: $backup"
    } else {
        [IO.File]::Move($temp, $destination)
        Write-Log "Nainstalovan prikaz ID $remoteId do $destination"
    }
    Write-Host "Soubor synchronizovan, ID $remoteId."
}

function Sync-Once([string]$Folder) {
    try {
        $remote = Get-RemoteConfig
        Write-Config -Folder $Folder -Text $remote.Text -RemoteMap $remote.Map
    } catch {
        Write-Log "Chyba synchronizace: $($_.Exception.Message)"
        Write-Host "Synchronizace se nepovedla: $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

if ($Mode -eq 'Uninstall') {
    Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
    $startupCommand = Join-Path ([Environment]::GetFolderPath('Startup')) 'GoldRepeatSync.cmd'
    Remove-Item -LiteralPath $startupCommand -Force -ErrorAction SilentlyContinue
    Write-Host 'Automaticka synchronizace byla odebrana.'
    exit 0
}

if ($Mode -eq 'Install') {
    $TargetFiles = Get-SelectedFilesFolder
    $remote = Get-RemoteConfig
    Write-Host ''
    Write-Host "Cilova slozka: $TargetFiles"
    Write-Host "Online konfigurace ID $($remote.Map['ID']): MASTER=$($remote.Map['MASTER']), R1=$($remote.Map['R1']), SYMBOL=$($remote.Map['SYMBOL'])" -ForegroundColor Cyan
    Write-Host 'Pokud EA soubor cte, tato konfigurace muze otevrit demo obchod podle zadanych cen.' -ForegroundColor Yellow
    $confirm = Read-Host 'Pro prvni synchronizaci a zapnuti automatickeho stahovani napis ANO'
    if ($confirm -cne 'ANO') { Write-Host 'Beze zmen.'; exit 0 }

    Write-Config -Folder $TargetFiles -Text $remote.Text -RemoteMap $remote.Map
    $installedScript = Join-Path $dataRoot 'GoldRepeatSync.ps1'
    if ($PSCommandPath -ne $installedScript) { Copy-Item -LiteralPath $PSCommandPath -Destination $installedScript -Force }
    $psExe = Join-Path $PSHOME 'powershell.exe'
    $argument = '-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}" -Mode Watch -TargetFiles "{1}"' -f $installedScript, $TargetFiles
    $action = New-ScheduledTaskAction -Execute $psExe -Argument $argument
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User ("{0}\{1}" -f $env:USERDOMAIN, $env:USERNAME)
    $principal = New-ScheduledTaskPrincipal -UserId ("{0}\{1}" -f $env:USERDOMAIN, $env:USERNAME) -LogonType Interactive -RunLevel Limited
    $settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -StartWhenAvailable
    $taskCreated = $false
    try {
        Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Description 'Stahuje Gold Repeat prikaz z GitHubu kazdou minutu.' -Force | Out-Null
        Start-ScheduledTask -TaskName $taskName
        $taskCreated = $true
    } catch {
        $startupCommand = Join-Path ([Environment]::GetFolderPath('Startup')) 'GoldRepeatSync.cmd'
        $commandLine = 'powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}" -Mode Watch -TargetFiles "{1}"' -f $installedScript, $TargetFiles
        Set-Content -LiteralPath $startupCommand -Value "@echo off`r`nstart `"`" /min $commandLine`r`n" -Encoding ASCII
        Write-Log "Planovac uloh nebyl dostupny; pouzita slozka Po spusteni: $($_.Exception.Message)"
    }
    if ($taskCreated) {
        Write-Host 'Hotovo. Synchronizace se spusti pri prihlaseni do Windows a kontroluje GitHub kazdou minutu.' -ForegroundColor Green
    } else {
        Write-Host 'Hotovo. Synchronizace se spusti po prihlaseni pres slozku Po spusteni a kontroluje GitHub kazdou minutu.' -ForegroundColor Green
    }
    Write-Host "Log: $logPath"
    exit 0
}

if (-not $TargetFiles) { throw 'Pro rezim Watch nebo Once je nutne zadat -TargetFiles.' }
if ($Mode -eq 'Once') { Sync-Once $TargetFiles; exit 0 }

while ($true) {
    Sync-Once $TargetFiles
    Start-Sleep -Seconds 60
}
