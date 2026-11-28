# Export a complete, versioned SDK independently of the kernel and image.
param(
    [Parameter(Mandatory)][string]$OutputDirectory,
    [Parameter(Mandatory)][string]$LibrariesRoot,
    [Parameter(Mandatory)][string]$RecoveryRepository,
    [Parameter(Mandatory)][string]$HostToolsRoot,
    [Parameter(Mandatory)][string]$RuntimeBundle,
    [Parameter(Mandatory)][string]$RuntimeBundleSha256
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$sdk = Split-Path $PSScriptRoot -Parent
$core = Split-Path $sdk -Parent
. (Join-Path $PSScriptRoot 'ProfileData.ps1')
. (Join-Path $PSScriptRoot 'ProfileSources.ps1')
$config = Read-R4SdkProfiles $sdk
$version = $config.sdk_version
$destination = [IO.Path]::GetFullPath($OutputDirectory)
if (Test-Path -LiteralPath $destination) { throw "The release directory already exists: $destination" }
$LibrariesRoot = [IO.Path]::GetFullPath($LibrariesRoot)
$RecoveryRepository = [IO.Path]::GetFullPath($RecoveryRepository)
$HostToolsRoot = [IO.Path]::GetFullPath($HostToolsRoot)
$RuntimeBundle = [IO.Path]::GetFullPath($RuntimeBundle)
function Digest([string]$File) { (Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash.ToLowerInvariant() }
function Save-Json([string]$File, $Value) {
    [IO.File]::WriteAllText($File, ($Value | ConvertTo-Json -Depth 100) + [Environment]::NewLine, [Text.UTF8Encoding]::new($false))
}
function Run([string]$Program, [string[]]$Arguments) {
    & $Program @Arguments | Out-Host
    if ($LASTEXITCODE) { throw "Command failed ($LASTEXITCODE): $Program" }
}
if ((Digest $RuntimeBundle) -cne $RuntimeBundleSha256) { throw 'The system-library input does not match its declared SHA-256.' }
$head = (& git -C $core rev-parse HEAD) -join ''
if ($LASTEXITCODE -ne 0 -or $head -cnotmatch '^[0-9a-f]{40}$') { throw 'A clean Core checkout is required.' }
$parent = [IO.Directory]::CreateDirectory((Split-Path $destination -Parent)).FullName
$temp = [IO.Directory]::CreateDirectory((Join-Path $parent ('.sdk-export-'+[Guid]::NewGuid().ToString('N')))).FullName
$payload = [IO.Directory]::CreateDirectory((Join-Path $temp 'Payload')).FullName
$content = [IO.Directory]::CreateDirectory((Join-Path $temp 'Content')).FullName
$assets = [Collections.Generic.List[object]]::new()
function Add-Asset([string]$Role, [string]$Name, [string]$Prefix = '') {
    $asset = @{role=$Role; path=$Name}
    if ($Prefix) { $asset.prefix=$Prefix }
    $assets.Add($asset)
}
function Source-Archive([string]$Label, [string]$Role, [string]$Version, [string]$Repository, [string]$Tree, [string]$Prefix) {
    $file = "R4OS-$Label-$Version-source.tar.gz"
    $archive = Join-Path $payload $file
    Run 'git' @('-C', $Repository, 'archive', '--format=tar.gz', "--prefix=$Prefix/", "--output=$archive", $Tree)
    Run 'tar' @('-xzf', $archive, '-C', $content)
    Add-Asset $Role $file $Prefix
}
try {
    $sources = $config.Components.repositories
    Source-Archive SDK sdk-source $version $core ("${head}:SDK") SDK
    $contract = $sources.contract
    Source-Archive Contract contract-source $contract.version $core ($contract.commit+':'+$contract.source_subdir) CONTRACT
    Source-Archive Libraries libraries-source $sources.libraries.version $LibrariesRoot $sources.libraries.commit LIBRARIES
    $recovery = $sources.'recovery-sdk'.commit
    $recoveryVersion = ((& git -C $RecoveryRepository show ($recovery+':VERSION.R4S')) -join '').TrimStart([char]0xfeff)
    if ($LASTEXITCODE -or $recoveryVersion -cnotmatch '^RECOVERY_VERSION=([0-9]+\.[0-9]+\.[0-9]+)$') { throw 'Missing version of the selected Recovery snapshot.' }
    Source-Archive Recovery recovery-sources $Matches[1] $RecoveryRepository $recovery RECOVERY

    $tools = Join-Path $content 'Tools'
    Copy-Item -LiteralPath $HostToolsRoot -Destination $tools -Recurse
    foreach ($name in @('LICENSE','NOTICE','THIRD_PARTY_NOTICES.md')) { Copy-Item -LiteralPath (Join-Path $sdk $name) -Destination $tools -Force }
    $toolsName = "R4OS-Rust-Tools-$version.tar.gz"
    Run 'tar' @('-czf', (Join-Path $payload $toolsName), '-C', $content, 'Tools')
    Add-Asset tools $toolsName Tools

    Run 'tar' @('-xzf', $RuntimeBundle, '-C', $content)
    $runtime = Join-Path $content 'SystemLibraries'
    $manifestFile = Join-Path $runtime 'MANIFEST.json'
    $previous = Get-Content -Raw -LiteralPath $manifestFile | ConvertFrom-Json -AsHashtable
    $entries = @($previous.entries)
    $selection = @($config.Components.sets.system.system_libraries)
    if (($entries.Count -ne $selection.Count) -or @(Compare-Object ($entries.id | Sort-Object) ($selection | Sort-Object)).Count) { throw 'The supplied runtime library set differs from the selected SDK profile.' }
    foreach ($entry in $entries) {
        $library = $config.Components.libraries[$entry.id]
        if ($entry.file -cne ($library.name+'.R4L') -or $entry.name -cne $library.name -or $entry.version -cne $library.version -or $entry.target -cne $library.target -or $entry.manifest_sha256 -cne $library.manifest_sha256) { throw "Runtime identity differs: $($entry.id)" }
        $body = Join-Path $runtime $entry.file
        if ((Get-Item -LiteralPath $body).Length -ne $entry.bytes -or (Digest $body) -cne $entry.sha256) { throw "Runtime payload differs: $($entry.id)" }
    }
    $libVersion = $sources.libraries.version
    Save-Json $manifestFile @{schema=1; sdk_version=$version; libraries_version=$libVersion; source_commit=$sources.libraries.commit; source_archive="R4OS-Libraries-$libVersion-source.tar.gz"; input_sha256=$RuntimeBundleSha256; entries=$entries}
    $runtimeName = "R4OS-SystemLibraries-$libVersion-x86_64.tar.gz"
    Run 'tar' @('-czf', (Join-Path $payload $runtimeName), '-C', $content, 'SystemLibraries')
    Add-Asset system-libraries $runtimeName SystemLibraries

    $roots = @{contract=(Join-Path $content 'CONTRACT'); libraries=(Join-Path $content 'LIBRARIES')}
    foreach ($name in @('sdk','contract','libraries')) { $roots["recovery-$name"]=Join-Path (Join-Path $content 'RECOVERY') $sources["recovery-$name"].source_subdir }
    $rootsFile = Join-Path $temp 'roots.json'
    Save-Json $rootsFile $roots
    $unpacked = Join-Path $content 'SDK'
    $capabilities = Join-Path $temp 'Capabilities'
    Run 'pwsh' @('-NoProfile','-File',(Join-Path $unpacked 'Tools/Test-Capabilities.ps1'),'-SdkRoot',$unpacked,'-ToolsRoot',$tools,'-WorkRoot',$capabilities)
    Copy-Item -LiteralPath (Join-Path $capabilities 'capabilities.json') -Destination (Join-Path $payload 'r4os-sdk-capabilities-v3.json')
    Add-Asset capabilities r4os-sdk-capabilities-v3.json
    Save-Json (Join-Path $payload 'SDK-Qualification.json') @{schema=1; result='PASS'; sdk_version=$version; core_commit=$head; host=[System.Runtime.InteropServices.RuntimeInformation]::OSDescription; capabilities=(Get-Content -Raw (Join-Path $capabilities 'result.json')|ConvertFrom-Json -AsHashtable); runtime_input_sha256=$RuntimeBundleSha256; runtime_libraries=$entries.Count; scope='Extracted profiles, capabilities, matched host tools and declared runtime identities.'}
    Add-Asset qualification SDK-Qualification.json
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Package-Readme.txt') -Destination (Join-Path $payload 'README.txt')
    Add-Asset readme README.txt
    $mapping=Join-Path $temp 'assets.json'
    Save-Json $mapping $assets.ToArray()
    $manifest=Join-Path $payload 'SDK-Release.json'
    $base="https://github.com/R4OSDev/r4os-core/releases/download/v$version/"
    $common=@('-RootsFile',$rootsFile,'-ToolsRoot',$tools,'-PayloadRoot',$payload)
    Run 'pwsh' (@('-NoProfile','-File',(Join-Path $PSScriptRoot 'Package.ps1'),'-Action','Manifest','-SdkRoot',$sdk,'-AssetsFile',$mapping,'-ReleaseBaseUrl',$base,'-Output',$manifest)+$common)
    Run 'pwsh' (@('-NoProfile','-File',(Join-Path $unpacked 'Tools/Package.ps1'),'-Action','Verify','-SdkRoot',$unpacked,'-Manifest',$manifest)+$common)
    $checksums = @(Get-ChildItem -LiteralPath $payload -File | Sort-Object Name | ForEach-Object { (Digest $_.FullName)+'  '+$_.Name })
    [IO.File]::WriteAllLines((Join-Path $payload 'SHA256SUMS.txt'), [string[]]$checksums, [Text.UTF8Encoding]::new($false))
    [IO.Directory]::Move($payload, $destination)
    Write-Host "SDK ${version}: $destination"
} finally {
    if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force -Recurse }
}
