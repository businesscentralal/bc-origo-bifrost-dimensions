$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/SharedAlpacaContainer.ps1"
function Assert($Condition, $Message) { if (!$Condition) { throw $Message } }
function MustThrow([scriptblock] $Action, [string] $Message) {
    $threw = $false
    try { & $Action } catch { $threw = $true }
    Assert $threw $Message
}
$temp = Join-Path ([IO.Path]::GetTempPath()) ('bifrost-shared-tests-' + [guid]::NewGuid())
New-Item -ItemType Directory -Path $temp | Out-Null
$saved = @{}
foreach ($name in @('GITHUB_OUTPUT','GITHUB_ENV','_buildMode','BIFROST_EXPECTED_CONTAINER_ID','BIFROST_CONTAINER_ID','BIFROST_TEST_APP_PUBLISHED','ALPACA_CONTAINER_ID','ALPACA_BACKEND_URL')) { $saved[$name] = [Environment]::GetEnvironmentVariable($name) }
try {
    $settings = Get-Content -LiteralPath "$PSScriptRoot/../.AL-Go/settings.json" -Raw | ConvertFrom-Json
    $testSettings = @($settings.conditionalSettings | Where-Object { 'Test' -in $_.buildModes })
    $defaultSettings = @($settings.conditionalSettings | Where-Object { 'Default' -in $_.buildModes })
    Assert ($testSettings.settings.skipUpgrade -contains $true) 'Test must skip previous-release upgrade validation.'
    Assert (!$settings.skipUpgrade -and !($defaultSettings.settings.skipUpgrade -contains $true)) 'Default upgrade validation was disabled.'
    foreach ($hookPath in @('tools/Get-SharedAlpacaBuildOrder.ps1','tools/SharedAlpacaContainer.ps1','tools/Test-SharedAlpacaContainer.ps1','tools/fixtures/alpaca-v2.11/Wait-AlpacaContainerReady.psm1')) {
        Assert (@($settings.fullBuildPatterns | Where-Object { $hookPath -like ($_ -replace '\\','/') }).Count -gt 0) "Changes to $hookPath must trigger a full build."
    }
    $env:GITHUB_OUTPUT = ''; $env:GITHUB_ENV = ''
    $dimension = @{project='.'; buildMode='Default'; githubRunner='["ubuntu-latest"]'; githubRunnerShell='pwsh'}
    $testDimension = $dimension.Clone(); $testDimension.buildMode = 'Test'
    $plan = @(@{projects=@('.');projectsCount=1;buildDimensions=@($dimension,$testDimension)})
    $json = ConvertTo-Json -InputObject $plan -Depth 10 -Compress
    $filtered = & "$PSScriptRoot/Get-SharedAlpacaBuildOrder.ps1" -BuildOrderJson $json | ConvertFrom-Json
    Assert ($filtered[0].buildDimensions.Count -eq 1 -and $filtered[0].buildDimensions[0].buildMode -eq 'Default') 'Creation plan did not filter Test.'
    $testDimension.githubRunnerShell = 'powershell'
    MustThrow { & "$PSScriptRoot/Get-SharedAlpacaBuildOrder.ps1" -BuildOrderJson (ConvertTo-Json -InputObject $plan -Depth 10 -Compress) } 'Mismatched runners were accepted.'
    $testDimension.githubRunnerShell = 'pwsh'; $testDimension.buildMode = 'Other'
    MustThrow { & "$PSScriptRoot/Get-SharedAlpacaBuildOrder.ps1" -BuildOrderJson (ConvertTo-Json -InputObject $plan -Depth 10 -Compress) } 'Unsupported modes were accepted.'
    # Mock the external control plane only; exercise real local adaptation and publish gates.
    function Import-Module { param($Name, $Scope, [switch]$DisableNameChecking) }
    function Get-AlpacaContainer { param($Project,$Token,$BuildMode) Assert ($BuildMode -eq 'Default') 'Wrong lookup mode'; @([pscustomobject]@{Id='shared-123'}) }
    $override = Join-Path $temp 'PipelineInitialize.ps1'
    '$buildMode = $env:_buildMode' | Set-Content $override
    $readyFixture = Join-Path $PSScriptRoot 'fixtures/alpaca-v2.11/Wait-AlpacaContainerReady.psm1'
    Assert (Test-Path -LiteralPath $readyFixture) 'The Alpaca v2.11 readiness fixture is missing.'
    New-Item -ItemType Directory -Path (Join-Path $temp 'Modules') | Out-Null
    Copy-Item -LiteralPath $readyFixture -Destination (Join-Path $temp 'Modules/Wait-AlpacaContainerReady.psm1')
    $env:_buildMode = 'Test'; $env:BIFROST_EXPECTED_CONTAINER_ID = 'shared-123'
    Initialize-BifrostSharedContainer -OverridePath $override -ScriptsPath $temp -BackendUrl 'https://example.invalid/'
    $patchedReady = Get-Content -LiteralPath (Join-Path $temp 'Modules/Wait-AlpacaContainerReady.psm1') -Raw
    Assert ($patchedReady.Contains('Bifrost readiness timeout start') -and $patchedReady.Contains('.AddMinutes(10)') -and $patchedReady.Contains('.AddMinutes(5)')) 'Test initialization did not bound the readiness wait at 10 minutes / 5 minutes without a new line.'
    Assert ($patchedReady.Contains('Invoke-BifrostSkipReplayedReadyLog')) 'Test initialization did not install the reused-container probe.'
    Assert ($env:_buildMode -eq 'Test') 'Test compilation/dependency mode was changed.'
    Assert ((Get-Content $override -Raw).Contains('$buildMode = ''Default''')) 'Container override was not adapted.'
    $env:BIFROST_EXPECTED_CONTAINER_ID = 'wrong'
    MustThrow { Initialize-BifrostSharedContainer -OverridePath $override -ScriptsPath $temp -BackendUrl 'https://example.invalid/' } 'Wrong physical container was accepted.'
    $env:BIFROST_EXPECTED_CONTAINER_ID = 'shared-123'
    MustThrow { Initialize-BifrostSharedContainer -OverridePath $override -ScriptsPath $temp -BackendUrl 'https://example.invalid/' } 'Incompatible vendor initialization was accepted.'
    $mainAppPath = Join-Path $temp 'MainApp.app'; $testPath = Join-Path $temp 'Tests.app'
    function WriteFixture([string]$Path,[bool]$Grant) {
        $stream = [IO.File]::Create($Path)
        $zip = [IO.Compression.ZipArchive]::new($stream,[IO.Compression.ZipArchiveMode]::Create)
        $entry = $zip.CreateEntry('NavxManifest.xml')
        $writer = [IO.StreamWriter]::new($entry.Open())
        try { $writer.Write("<Package><App/><InternalsVisibleTo>$(if ($Grant) {'<App Id=""b5c614e9-7a4c-4a12-a568-57aeb3f9ee50""/>'})</InternalsVisibleTo></Package>") }
        finally { $writer.Dispose(); $zip.Dispose(); $stream.Dispose() }
    }
    WriteFixture $mainAppPath $true; WriteFixture $testPath $false
    $apps = @($mainAppPath)
    function GetCompilerFolder { 'mock-compiler' }
    function GetAppInfo {
        param($AppFiles,$compilerFolder)
        foreach ($file in $AppFiles) { [pscustomobject]@{Id=$(if ($file -eq $mainAppPath) {'a28df59b-665a-4e29-a84b-8fa4de15eec1'} else {'b5c614e9-7a4c-4a12-a568-57aeb3f9ee50'}); Version='28.0.0.0'; Path=$file} }
    }
    function Get-AlpacaAppInfo { param($Token,$ContainerName) [pscustomobject]@{Id='a28df59b-665a-4e29-a84b-8fa4de15eec1';Version='28.0.0.0'} }
    $calls = [Collections.Generic.List[string]]::new()
    $publisher = { param($Parameters) foreach ($file in $Parameters.appFile) { $calls.Add([IO.Path]::GetFileName($file)) } }
    $env:ALPACA_CONTAINER_ID = 'shared-123'; $env:BIFROST_TEST_APP_PUBLISHED = ''
    MustThrow { Invoke-BifrostSharedPublish -Parameters @{appFile=@($testPath)} -Publisher $publisher } 'Test app was deployed before MainApp.'
    Assert ($calls.Count -eq 0) 'Publisher was called despite the failed gate.'
    Invoke-BifrostSharedPublish -Parameters @{appFile=@($testPath,$mainAppPath)} -Publisher $publisher
    Assert (($calls -join ',') -eq 'MainApp.app,Tests.app') 'MainApp was not republished first in a mixed batch.'
    $env:BIFROST_TEST_APP_PUBLISHED = ''; $calls.Clear()
    WriteFixture $mainAppPath $false
    MustThrow { Invoke-BifrostSharedPublish -Parameters @{appFile=@($mainAppPath)} -Publisher $publisher } 'Missing compiled friend grant was accepted.'
    Assert ($calls.Count -eq 0) 'MainApp with no grant was published.'
    $env:_buildMode = 'Default'
    Invoke-BifrostSharedPublish -Parameters @{appFile=@($mainAppPath)} -Publisher $publisher
    Assert ($calls.Count -eq 1) 'Default publishing was changed.'

    # #393: reused Test container, replayed log, and the bounded wait. The fixture is Alpaca v2.11.
    function Write-AlpacaOutput { param($Message) }
    function Write-AlpacaDebug { param($Message) }
    function Write-AlpacaError { param($Message) }
    function Write-AlpacaWarning { param($Message) }
    function Write-AlpacaGroupStart { param($Message) }
    function Write-AlpacaGroupEnd { param($Message) }
    function Get-AlpacaAuthenticationHeaders { param($Token) @{ TestState = $script:logState } }
    function Get-AlpacaEndpointUrlWithParam { param($Controller, $Endpoint, $Ressource, $RouteSuffix, $QueryParams) 'https://example.invalid/logs?tailLines=5000' }
    $savedOwner = $env:GITHUB_REPOSITORY_OWNER; $savedRepo = $env:GITHUB_REPOSITORY
    $env:GITHUB_REPOSITORY_OWNER = 'businesscentralal'
    $env:GITHUB_REPOSITORY = 'businesscentralal/bc-origo-bifrost-dimensions'
    function Get-ReadyWaitRunner([string] $Name, [double] $Timeout, [double] $Stall) {
        $root = Join-Path $temp $Name
        New-Item -ItemType Directory -Path (Join-Path $root 'Modules') | Out-Null
        Copy-Item -LiteralPath $readyFixture -Destination (Join-Path $root 'Modules/Wait-AlpacaContainerReady.psm1')
        $script:BifrostReadyWaitTimeoutMinutes = $Timeout
        $script:BifrostReadyWaitStallMinutes = $Stall
        Set-BifrostReadyWaitTimeout -ScriptsPath $root
        $patched = Join-Path $root 'Modules/Wait-AlpacaContainerReady.psm1'
        $parseTokens = $null; $parseErrors = $null
        [void][Management.Automation.Language.Parser]::ParseFile($patched, [ref]$parseTokens, [ref]$parseErrors)
        Assert ($parseErrors.Count -eq 0) "The readiness patch in $Name does not parse."
        $runner = Join-Path $root 'Wait-AlpacaContainerReady.ps1'
        $text = (Get-Content -LiteralPath $patched -Raw) -replace '(?m)^Export-ModuleMember.*$', ''
        [IO.File]::WriteAllText($runner, $text)
        return $runner
    }
    $script:logState = [hashtable]::Synchronized(@{ Calls = 0; Mode = 'noise' })
    function Invoke-AlpacaApiRequest {
        param($Url, $Method, $Headers, $Body)
        $Headers.TestState.Calls++
        switch ($Headers.TestState.Mode) {
            'noise' { return "EntryType : Information`n" }
            'ready' { return "EntryType : Information`nReady for connections!`n" }
            'rotate' {
                $lines = 1..5000 | ForEach-Object { 'EntryType : Information' }
                if ($Headers.TestState.Calls -ge 2) { $lines[0] = 'Ready for connections!' }
                return ($lines -join "`n") + "`n"
            }
            'slow' { [Threading.Thread]::Sleep(2000); return "EntryType : Information`nReady for connections!`n" }
            'full' { return ((1..5000 | ForEach-Object { 'EntryType : Information' }) -join "`n") + "`n" }
        }
    }
    $env:_buildMode = 'Test'
    $env:BIFROST_EXPECTED_CONTAINER_ID = 'shared-123'
    $env:BIFROST_CONTAINER_ID = 'shared-123'
    $env:BIFROST_READY_WAIT_EXPIRED = ''
    $env:ALPACA_CONTAINER_ID = 'shared-123'
    function Get-AlpacaAppInfo { param($Token, $ContainerName) [pscustomobject]@{ Id = 'a28df59b-665a-4e29-a84b-8fa4de15eec1'; Version = '28.0.2.0' } }
    . (Get-ReadyWaitRunner 'ready-happy' 10 5)
    Wait-AlpacaContainerReady -ContainerName 'shared-123' -Token 'token' -SleepSeconds 5 -InitialSleepSeconds 15
    Assert ($script:logState.Calls -eq 0) 'A reused container that answered app-info still read the replayed log.'
    Assert (-not $env:BIFROST_READY_WAIT_EXPIRED) 'A ready reused container recorded a readiness timeout.'
    # Invalid: the service check fails and the replayed log never contains the ready line.
    $script:logState.Calls = 0
    $script:logState.Mode = 'full'
    $env:BIFROST_READY_WAIT_EXPIRED = ''
    function Get-AlpacaAppInfo { param($Token, $ContainerName) throw 'app info unavailable' }
    . (Get-ReadyWaitRunner 'ready-invalid' 1 0.01)
    $invalid = ''
    try { Wait-AlpacaContainerReady -ContainerName 'shared-123' -Token 'token' -SleepSeconds 1 -InitialSleepSeconds 0 } catch { $invalid = $_.Exception.Message }
    Assert ($invalid -like 'Bifrost: container shared-123 readiness wait read no new log line for 0.01 minutes*') "A replayed full log tail did not fail fast: $invalid"
    Assert ($script:logState.Calls -gt 0) 'The fallback wait did not read the container log.'
    # Edge: a full tail that rotates without growing is progress, and its new ready line is found.
    $script:logState.Calls = 0
    $script:logState.Mode = 'rotate'
    $env:BIFROST_READY_WAIT_EXPIRED = ''
    . (Get-ReadyWaitRunner 'ready-rotate' 1 0.5)
    Wait-AlpacaContainerReady -ContainerName 'shared-123' -Token 'token' -SleepSeconds 0 -InitialSleepSeconds 0
    Assert (-not $env:BIFROST_READY_WAIT_EXPIRED -and $script:logState.Calls -ge 2) 'A rotating full tail with a new ready line was treated as a stall.'
    # Edge: a log answer that arrives after the deadline is refused even when it holds the ready line.
    $script:logState.Calls = 0
    $script:logState.Mode = 'slow'
    $env:BIFROST_READY_WAIT_EXPIRED = ''
    . (Get-ReadyWaitRunner 'ready-slow' 0.005 1)
    $late = ''
    $elapsed = [Diagnostics.Stopwatch]::StartNew()
    try { Wait-AlpacaContainerReady -ContainerName 'shared-123' -Token 'token' -SleepSeconds 0 -InitialSleepSeconds 0 } catch { $late = $_.Exception.Message }
    $elapsed.Stop()
    Write-Host "Bounded readiness check: $($elapsed.ElapsedMilliseconds) ms (300 ms deadline; 2000 ms blocked request)."
    Assert ($late -like '*request exceeded the remaining deadline*') "A stalled log request was not cancelled: $late"
    Assert ($script:logState.Calls -eq 1) 'The stalled-log regression did not reach log I/O.'
    Assert ($elapsed.ElapsedMilliseconds -lt 1400) "Log I/O exceeded the 300 ms deadline tolerance: $($elapsed.ElapsedMilliseconds) ms."
    # A blocked live app-info probe is supervised too; it cannot postpone the log deadline.
    function Get-AlpacaAppInfo { param($Token, $ContainerName) [Threading.Thread]::Sleep(2000); [pscustomobject]@{ Id = 'app'; Version = '1.0.0.0' } }
    $script:logState.Calls = 0
    . (Get-ReadyWaitRunner 'app-info-slow' 0.005 1)
    $late = ''
    $elapsed.Restart()
    try { Wait-AlpacaContainerReady -ContainerName 'shared-123' -Token 'token' -SleepSeconds 0 -InitialSleepSeconds 0 } catch { $late = $_.Exception.Message }
    $elapsed.Stop()
    Write-Host "Bounded readiness check: $($elapsed.ElapsedMilliseconds) ms (300 ms deadline; 2000 ms blocked request)."
    Assert ($late -like '*request exceeded the remaining deadline*') "A stalled app-info request was not cancelled: $late"
    Assert ($elapsed.ElapsedMilliseconds -lt 1400) "App-info I/O exceeded the 300 ms deadline tolerance: $($elapsed.ElapsedMilliseconds) ms."
    Assert ($script:logState.Calls -eq 0) 'The expired app-info probe started another request.'
    # A long initial sleep must share the same deadline rather than delaying it.
    $env:_buildMode = 'Default'
    . (Get-ReadyWaitRunner 'initial-sleep-bounded' 0.005 1)
    $late = ''
    $elapsed.Restart()
    try { Wait-AlpacaContainerReady -ContainerName 'shared-123' -Token 'token' -SleepSeconds 0 -InitialSleepSeconds 15 } catch { $late = $_.Exception.Message }
    $elapsed.Stop()
    Assert ($late -like '*not ready after*' -and $elapsed.ElapsedMilliseconds -lt 1400) 'Initial sleep overran the readiness deadline.'

    # Edge: Default keeps the log wait even when app-info would succeed, and a ready line still passes.
    $script:logState.Calls = 0
    $script:logState.Mode = 'ready'
    $env:_buildMode = 'Default'
    $env:BIFROST_READY_WAIT_EXPIRED = ''
    function Get-AlpacaAppInfo { param($Token, $ContainerName) [pscustomobject]@{ Id = 'a28df59b-665a-4e29-a84b-8fa4de15eec1'; Version = '28.0.2.0' } }
    . (Get-ReadyWaitRunner 'ready-default' 1 1)
    Wait-AlpacaContainerReady -ContainerName 'shared-123' -Token 'token' -SleepSeconds 0 -InitialSleepSeconds 0
    Assert ($script:logState.Calls -gt 0) 'Default skipped the startup log because app-info answered.'
    Assert (-not $env:BIFROST_READY_WAIT_EXPIRED) 'A Default container that reached the ready line was timed out.'
    # Edge: a mismatched container id does not skip, and a later ready line still passes.
    $script:logState.Calls = 0
    $env:_buildMode = 'Test'
    $env:BIFROST_EXPECTED_CONTAINER_ID = 'other-container'
    $env:BIFROST_CONTAINER_ID = 'other-container'
    $env:BIFROST_READY_WAIT_EXPIRED = ''
    Wait-AlpacaContainerReady -ContainerName 'shared-123' -Token 'token' -SleepSeconds 0 -InitialSleepSeconds 0
    Assert ($script:logState.Calls -gt 0) 'A different container id skipped the startup log.'
    # Production commands live in nested modules and use private sibling helpers.
    # Exercise that import path, not just standalone mock functions.
    $moduleRoot = Join-Path $temp 'request-module'
    New-Item -ItemType Directory -Path $moduleRoot | Out-Null
    @'
function Get-PrivateReadyAnswer { [pscustomobject]@{ Id = 'module-app'; Version = '1.0.0.0' } }
Export-ModuleMember -Function Get-PrivateReadyAnswer
'@ | Set-Content (Join-Path $moduleRoot 'Helper.psm1')
    @'
function Get-MockedAppInfo { param($Token, $ContainerName) Get-PrivateReadyAnswer }
Export-ModuleMember -Function Get-MockedAppInfo
'@ | Set-Content (Join-Path $moduleRoot 'Request.psm1')
    "@{ ModuleVersion = '1.0'; NestedModules = @('Helper.psm1','Request.psm1'); FunctionsToExport = '*' }" | Set-Content (Join-Path $moduleRoot 'Alpaca.psd1')
    Microsoft.PowerShell.Core\Import-Module (Join-Path $moduleRoot 'Alpaca.psd1') -Global -Force
    try {
        $answer = @(Invoke-BifrostReadyRequest -Command (Get-Command Get-MockedAppInfo) -Parameters @{ Token = 'mock'; ContainerName = 'mock' } -Deadline ([datetime]::UtcNow.AddSeconds(5)) -ContainerName 'mock')
        Assert ($answer.Count -eq 1 -and $answer[0].Id -eq 'module-app') 'The supervised request lost private sibling module helpers.'
    } finally { Remove-Module Alpaca -Force }

    # Repeating the patch is a no-op, a changed script is refused, and a missing script is refused.
    $repeatRoot = Join-Path $temp 'ready-repeat'
    New-Item -ItemType Directory -Path (Join-Path $repeatRoot 'Modules') | Out-Null
    Copy-Item -LiteralPath $readyFixture -Destination (Join-Path $repeatRoot 'Modules/Wait-AlpacaContainerReady.psm1')
    $script:BifrostReadyWaitTimeoutMinutes = 10
    $script:BifrostReadyWaitStallMinutes = 5
    Set-BifrostReadyWaitTimeout -ScriptsPath $repeatRoot
    $repeatText = Get-Content -LiteralPath (Join-Path $repeatRoot 'Modules/Wait-AlpacaContainerReady.psm1') -Raw
    Set-BifrostReadyWaitTimeout -ScriptsPath $repeatRoot
    Assert ((Get-Content -LiteralPath (Join-Path $repeatRoot 'Modules/Wait-AlpacaContainerReady.psm1') -Raw) -eq $repeatText) 'Repeating the readiness patch changed the script.'
    Assert ($repeatText.Contains('.AddMinutes(10)') -and $repeatText.Contains('.AddMinutes(5)')) 'The production Test limits were not written into the patch.'
    $brokenReady = Join-Path $temp 'broken-ready'
    New-Item -ItemType Directory -Path (Join-Path $brokenReady 'Modules') | Out-Null
    'function Wait-AlpacaContainerReady { }' | Set-Content (Join-Path $brokenReady 'Modules/Wait-AlpacaContainerReady.psm1')
    MustThrow { Set-BifrostReadyWaitTimeout -ScriptsPath $brokenReady } 'A changed Alpaca readiness script was adapted.'
    MustThrow { Set-BifrostReadyWaitTimeout -ScriptsPath (Join-Path $temp 'missing-ready') } 'A missing Alpaca readiness script was accepted.'
    # Default initialization writes the longer cold-start bound onto a fresh script.
    $defaultRoot = Join-Path $temp 'ready-default-init'
    New-Item -ItemType Directory -Path (Join-Path $defaultRoot 'Modules') | Out-Null
    Copy-Item -LiteralPath $readyFixture -Destination (Join-Path $defaultRoot 'Modules/Wait-AlpacaContainerReady.psm1')
    $defaultOverride = Join-Path $defaultRoot 'PipelineInitialize.ps1'
    '$buildMode = $env:_buildMode' | Set-Content $defaultOverride
    $env:_buildMode = 'Default'
    Initialize-BifrostSharedContainer -OverridePath $defaultOverride -ScriptsPath $defaultRoot -BackendUrl 'https://example.invalid/'
    $defaultPatched = Get-Content -LiteralPath (Join-Path $defaultRoot 'Modules/Wait-AlpacaContainerReady.psm1') -Raw
    Assert ($defaultPatched.Contains('.AddMinutes(20)') -and $defaultPatched.Contains('.AddMinutes(10)')) 'Default initialization did not bound the readiness wait at 20 minutes / 10 minutes without a new line.'
    $saved['GITHUB_REPOSITORY_OWNER'] = $savedOwner
    $saved['GITHUB_REPOSITORY'] = $savedRepo
    Write-Host 'Shared Alpaca pipeline checks passed: plan validation, mode preservation, physical identity, compatibility guard, republish ordering, missing grant, Default passthrough, reused-container live readiness, and the bounded replayed-log wait.'
} finally {
    foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name,$saved[$name]) }
    $resolved = (Resolve-Path -LiteralPath $temp).Path
    if ([IO.Path]::GetFileName($resolved) -notlike 'bifrost-shared-tests-*' -or [IO.Path]::GetDirectoryName($resolved).TrimEnd('\','/') -ne ([IO.Path]::GetTempPath()).TrimEnd('\','/')) { throw 'Unexpected test scratch path.' }
    Remove-Item -LiteralPath $resolved -Recurse -Force
}
