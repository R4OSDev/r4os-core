param(
    [Parameter(Mandatory)][string]$OutputDirectory,
    [Parameter(Mandatory)][string]$WorkDirectory,
    [Parameter(Mandatory)][string]$RustReleaseManifest,
    [string]$SdkRoot = (Split-Path $PSScriptRoot -Parent),
    [string]$ContractRoot
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$SdkRoot = [IO.Path]::GetFullPath($SdkRoot)
if (!$ContractRoot) { $ContractRoot = Join-Path (Split-Path $SdkRoot -Parent) 'Contract' }
$WorkDirectory = [IO.Path]::GetFullPath($WorkDirectory)
$builder = Join-Path $SdkRoot 'Build.ps1'
foreach ($platform in @('Linux', 'Windows')) {
    $target = if ($platform -eq 'Linux') { 'x86_64-linux-gnu' } else { 'x86_64-windows-msvc' }
    foreach ($part in @('packager-only','catalog-only','r4l-contract-generator-only')) {
        $arguments = @("-D$part=true", '--prefix', (Join-Path $WorkDirectory $platform))
        if (($platform -eq 'Linux' -and !$IsLinux) -or ($platform -eq 'Windows' -and !$IsWindows)) {
            $arguments += "-Dtarget=$target"
        }
        & $builder @arguments
        if ($LASTEXITCODE) { throw "Building $part for $platform failed." }
    }
}
foreach ($part in @('heap-runtime-only','facade-runtime-only')) {
    & $builder "-D$part=true" --prefix (Join-Path $WorkDirectory 'Runtime')
    if ($LASTEXITCODE) { throw "Building $part failed." }
}
$inputs = @{
    Destination = [IO.Path]::GetFullPath($OutputDirectory)
    SdkRoot = $SdkRoot
    ContractRoot = [IO.Path]::GetFullPath($ContractRoot)
    ReleaseManifest = [IO.Path]::GetFullPath($RustReleaseManifest)
    PackagerLinux = Join-Path $WorkDirectory 'Linux/bin/r4xbuilder'
    PackagerWindows = Join-Path $WorkDirectory 'Windows/bin/r4xbuilder.exe'
    CatalogLinux = Join-Path $WorkDirectory 'Linux/bin/module-catalog'
    CatalogWindows = Join-Path $WorkDirectory 'Windows/bin/module-catalog.exe'
    LibraryContractLinux = Join-Path $WorkDirectory 'Linux/bin/r4l-contract-gen'
    LibraryContractWindows = Join-Path $WorkDirectory 'Windows/bin/r4l-contract-gen.exe'
    HeapRuntime = Join-Path $WorkDirectory 'Runtime/lib/r4sdk_heap.o'
    FacadeRuntime = Join-Path $WorkDirectory 'Runtime/lib/r4sdk_facades.o'
    StorageRuntime = Join-Path $WorkDirectory 'Runtime/lib/r4sdk_storage.o'
}
& (Join-Path $SdkRoot 'Tools/Export-RustTools.ps1') @inputs
