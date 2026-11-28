R4OS SDK

The version, source commits, component versions, supported build profiles,
asset names and their SHA-256 hashes are recorded in SDK-Release.json.
Use SHA256SUMS.txt to check every release file, including the manifest.
Extract the six archives into one installation directory. Keep the SDK,
CONTRACT, LIBRARIES, RECOVERY, Tools and SystemLibraries directories.

Create roots.json with the absolute paths for contract, libraries,
recovery-sdk, recovery-contract and recovery-libraries. Recovery component
paths lie under RECOVERY/Platform. From the installation directory run:

pwsh -NoProfile -File SDK/Tools/Profile.ps1 -Action Validate
pwsh -NoProfile -File SDK/Tools/Package.ps1 -Action Verify -SdkRoot SDK -Manifest Payload/SDK-Release.json -PayloadRoot Payload -ToolsRoot Tools -RootsFile roots.json

With PowerShell 7, SDK/Tools/Setup.ps1 installs the versioned toolchains.
Select the installation with -InstallRoot. New-Project.ps1 creates projects
and Build-Project.ps1 builds with explicitly selected dependency roots.
The same commands apply on Windows and Linux.
