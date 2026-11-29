# Bind the SDK selected by the caller into a local Zig package graph.
function Get-R4SdkOwnerBuildFile {
    param(
        [Parameter(Mandatory)][string]$OwnerRoot,
        [Parameter(Mandatory)][string]$SdkRoot,
        [Parameter(Mandatory)][string]$CacheRoot
    )
    $owner=[IO.Path]::GetFullPath($OwnerRoot)
    $sdk=[IO.Path]::GetFullPath($SdkRoot)
    $manifest=[IO.File]::ReadAllText((Join-Path $owner 'build.zig.zon'))
    if($manifest -cmatch '\.r4os_sdk\s*='){throw 'The module SDK is selected by its local SDK_ROOT. Remove the r4os_sdk package declaration.'}
    $driver=[IO.File]::ReadAllText((Join-Path $sdk 'Tools/OwnerProject/build.zig'))
    $links=[ordered]@{project=$owner;sdk=$sdk}
    # Preserve the actual parent directories of local peers. Native owner tools
    # resolve sibling source folders relative to their own script locations.
    $cache=[IO.Directory]::CreateDirectory([IO.Path]::GetFullPath($CacheRoot)).FullName
    $viewLevel=Join-Path $cache 'owner'
    $manifest=[regex]::Replace($manifest,'(\.path\s*=\s*)"([^"\r\n]+)"',{
        param($match)
        $target=[IO.Path]::GetFullPath($match.Groups[2].Value.Replace('\\','/').Replace('\','/'),$owner)
        if(![IO.Directory]::Exists($target)){throw ('Local project dependency missing: '+$target)}
        $relative=[IO.Path]::GetRelativePath($viewLevel,$target)
        if([IO.Path]::IsPathRooted($relative)){
            # On a different Windows volume a relative path uses a junction
            # to that volume, retaining the directory ancestry below its root.
            $volume=[IO.Path]::GetPathRoot($target)
            $name='volume-'+$links.Count
            $links[$name]=$volume
            $relative=Join-Path $name ([IO.Path]::GetRelativePath($volume,$target))
        }
        $literal=$relative.Replace('\','/').Replace('"','\"')
        return $match.Groups[1].Value+'"'+$literal+'"'
    })
    $dependencies=[regex]::new('(\.dependencies\s*=\s*\.\{)')
    if(!$dependencies.IsMatch($manifest)){throw 'The Zig project manifest requires a dependencies table.'}
    $manifest=$dependencies.Replace($manifest,'$1 .r4os_sdk = .{ .path = "sdk" },',1)
    $utf8=[Text.UTF8Encoding]::new($false)
    $key=[string]::Join([char]0,@($owner,$sdk,$manifest,$driver))
    $digest=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($utf8.GetBytes($key))).ToLowerInvariant()
    $view=Join-Path $cache $digest
    $entry=Join-Path $view 'build.zig'
    if([IO.File]::Exists($entry)){return $entry}
    $stage=[IO.Directory]::CreateDirectory((Join-Path $cache ([Guid]::NewGuid().ToString('N')))).FullName
    try{
        foreach($link in $links.GetEnumerator()){
            $target=$link.Value
            if(![IO.Directory]::Exists($target)){throw ('Local project dependency missing: '+$target)}
            $path=Join-Path $stage $link.Key
            if($IsWindows){New-Item -ItemType Junction -Path $path -Target $target -ErrorAction Stop|Out-Null}
            else{[void][IO.Directory]::CreateSymbolicLink($path,$target)}
        }
        [IO.File]::WriteAllText((Join-Path $stage 'build.zig.zon'),$manifest,$utf8)
        [IO.File]::WriteAllText((Join-Path $stage 'build.zig'),$driver,$utf8)
        try{[IO.Directory]::Move($stage,$view)}catch [IO.IOException]{if(![IO.File]::Exists($entry)){throw}}
    }finally{
        if([IO.Directory]::Exists($stage)){
            foreach($name in $links.Keys){
                $path=Join-Path $stage $name
                if([IO.Directory]::Exists($path)){[IO.Directory]::Delete($path)}
            }
            [IO.Directory]::Delete($stage,$true)
        }
    }
    return $entry
}
