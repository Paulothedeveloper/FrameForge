# FrameForge - entrada. Sobe o servidor local e abre o programa numa janela
# propria (Edge em modo app, sem barra de endereco). Quando a janela fecha, o
# servidor e encerrado. Sem argumentos: pede permissao de administrador (UAC)
# so para o servidor; se a pessoa recusar, o programa abre em modo simulacao
# (nada e aplicado). O navegador nunca roda elevado.
#   -NoElevate  nao pede UAC (simulacao apenas)
#   -Demo <pasta>  modo de demonstracao do servidor (perfil de teste, nada e aplicado)
#   -Port <n>   porta fixa (padrao: primeira livre a partir de 47300)
param([switch]$NoElevate, [string]$Demo, [int]$Port = 0)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
$root = $PSScriptRoot

function Show-Error([string]$text) {
    [void][System.Windows.Forms.MessageBox]::Show($text, 'FrameForge', 'OK', 'Error')
}

# Uma janela por vez.
$created = $false
$mutex = New-Object System.Threading.Mutex($true, 'Local\FrameForge.Launcher', [ref]$created)
if (-not $created) { exit 0 }

try {
    $node = (Get-Command node.exe -ErrorAction SilentlyContinue | Select-Object -First 1).Source
    if (-not $node) { Show-Error 'O Node.js nao foi encontrado. Instale em nodejs.org e abra o FrameForge de novo.'; exit 1 }

    if (-not (Test-Path -LiteralPath (Join-Path $root 'node_modules\express'))) {
        $npm = Join-Path (Split-Path $node) 'npm.cmd'
        Start-Process -FilePath $npm -ArgumentList 'install --omit=dev' -WorkingDirectory $root -WindowStyle Hidden -Wait
    }

    if ($Port -le 0) {
        $Port = 47300
        while ($Port -lt 47400) {
            $probe = $null
            try {
                $probe = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, $Port)
                $probe.Start(); $probe.Stop(); break
            } catch { $Port++ } finally { if ($probe) { try { $probe.Stop() } catch {} } }
        }
    }
    $url = "http://127.0.0.1:$Port"

    $serverArgs = "`"$root\server.js`" --port $Port"
    if ($Demo) { $serverArgs += " --demo `"$Demo`"" }
    $started = $false
    if (-not $NoElevate -and -not $Demo) {
        try {
            Start-Process -FilePath $node -ArgumentList $serverArgs -WorkingDirectory $root -WindowStyle Hidden -Verb RunAs
            $started = $true
        } catch { $started = $false } # UAC recusado: segue em simulacao
    }
    if (-not $started) {
        Start-Process -FilePath $node -ArgumentList $serverArgs -WorkingDirectory $root -WindowStyle Hidden
    }

    $ready = $false
    for ($i = 0; $i -lt 100 -and -not $ready; $i++) {
        try { $ready = ((Invoke-WebRequest -Uri "$url/" -UseBasicParsing -TimeoutSec 2).StatusCode -eq 200) } catch { Start-Sleep -Milliseconds 300 }
    }
    if (-not $ready) { Show-Error 'O servidor do FrameForge nao respondeu. Tente abrir de novo.'; exit 1 }

    $browser = @(
        "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe",
        "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe",
        "$env:ProgramFiles\Google\Chrome\Application\chrome.exe",
        "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe"
    ) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

    if ($browser) {
        # Perfil proprio: o processo so termina quando a janela do FrameForge fecha.
        $profile = Join-Path $env:LOCALAPPDATA 'FrameForge\app-profile'
        $b = @("--app=$url", "--user-data-dir=`"$profile`"", '--window-size=1360,880', '--no-first-run', '--no-default-browser-check')
        Start-Process -FilePath $browser -ArgumentList $b -Wait
        try {
            Invoke-WebRequest -Uri "$url/quit" -Method Post -UseBasicParsing -TimeoutSec 5 -Headers @{ Origin = $url; 'X-FrameForge' = '1' } | Out-Null
        } catch {}
    } else {
        Start-Process $url
        Show-Error "Edge e Chrome nao foram encontrados; o FrameForge abriu no navegador padrao em $url. Para fechar o servidor, encerre o processo node.exe."
    }
} finally {
    if ($created) { $mutex.ReleaseMutex() }
    $mutex.Dispose()
}
