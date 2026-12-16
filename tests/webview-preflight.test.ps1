# Teste da checagem previa do WebView2 (app-shell/WebViewPreflight.cs): loader no lugar
# certo e runtime presente. Compila a classe com Add-Type, so mexe em pasta temporaria.
# Uso: pwsh -NoProfile -File tests/webview-preflight.test.ps1
# Sai com codigo 1 se qualquer afirmacao falhar.

$ErrorActionPreference = 'Stop'
# O csproj liga Nullable; aqui liga so para este arquivo.
$src = "#nullable enable`n" + (Get-Content -LiteralPath (Join-Path $PSScriptRoot '../app-shell/WebViewPreflight.cs') -Raw)
Add-Type -TypeDefinition $src -Language CSharp
$P = [FrameForgeApp.WebViewPreflight]

$script:fails = 0
function Assert {
    param([bool]$Condition, [string]$Message)
    if ($Condition) { Write-Output "PASS  $Message" }
    else { Write-Output "FAIL  $Message"; $script:fails++ }
}

$dir = Join-Path ([IO.Path]::GetTempPath()) ("frameforge-wv2-test-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $dir | Out-Null
try {
    Assert ($null -ne $P::LoaderProblem($dir, 'win-x64')) 'pasta sem WebView2Loader.dll acusa problema'
    Assert ($P::LoaderProblem($dir, 'win-x64') -like '*WebView2Loader.dll*') 'mensagem cita o WebView2Loader.dll'

    $native = Join-Path $dir 'runtimes/win-x64/native'
    New-Item -ItemType Directory -Path $native -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $native 'WebView2Loader.dll') -Value 'x'
    Assert ($null -eq $P::LoaderProblem($dir, 'win-x64')) 'loader em runtimes/<rid>/native (build sem RID) passa'
    Assert ($null -ne $P::LoaderProblem($dir, 'win-arm64')) 'loader de outra arquitetura nao conta'

    Set-Content -LiteralPath (Join-Path $dir 'WebView2Loader.dll') -Value 'x'
    Assert ($P::FindLoader($dir, 'win-arm64') -eq (Join-Path $dir 'WebView2Loader.dll')) 'loader ao lado do exe (publish com RID) passa'

    Assert ($null -ne $P::RuntimeProblem($null)) 'runtime ausente (versao nula) acusa problema'
    Assert ($null -ne $P::RuntimeProblem('  ')) 'runtime com versao vazia acusa problema'
    Assert ($null -eq $P::RuntimeProblem('131.0.2903.70')) 'runtime com versao passa'
    Assert (@('win-x64', 'win-x86', 'win-arm64') -contains $P::CurrentRid()) 'RID da arquitetura atual e conhecido'
}
finally {
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
}

if ($script:fails -gt 0) { Write-Output "$script:fails falha(s)"; exit 1 }
Write-Output 'OK'
