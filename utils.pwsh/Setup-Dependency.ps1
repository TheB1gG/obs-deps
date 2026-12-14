function Setup-Dependency {
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string] $Uri,
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string] $DestinationPath,
        [string] $Hash,
        [string] $Branch,
        [string] $PullRequest
    )

    if ( ! ( Test-Path function:Invoke-GitCheckout ) ) {
        . "${PSScriptRoot}/Invoke-GitCheckout.ps1"
    }

    if ( ! ( Test-Path function:Invoke-SafeWebRequest ) ) {
        . "${PSScriptRoot}/Invoke-SafeWebRequest.ps1"
    }

    if ( ! ( Test-Path function:Expand-ArchiveExt ) ) {
        . "${PSScriptRoot}/Expand-ArchiveExt.ps1"
    }

    # A cache hit sets SkipUnpack, but the dependency cache in .github/actions/build-deps only
    # matched '*_build_temp/*'. The per-target build roots are named windows_build_temp_<target>,
    # which do not end in '_build_temp', so they were never cached: a "hit" restored nothing but
    # the shared downloads dir (659,977 bytes on the x86 leg - exactly the VulkanSDK archive),
    # while SkipUnpack still suppressed every checkout and unpack. The source tree then never
    # appeared and the build died two stages later in Install with a confusing
    # "Cannot find path ...\windows_build_temp_x86\detours".
    # Skipping only makes sense for content that is actually on disk, so refuse it here rather
    # than fail late and obscurely. Cloning the tree anyway was considered and rejected: with
    # SkipBuild the source would be fetched but never compiled, and the package would silently
    # ship without the library it was supposed to install.
    $needsContent = ! ( Test-Path $DestinationPath )
    if ( $needsContent -and $script:SkipUnpack ) {
        throw "Skipping unpack for '${Uri}' but '$DestinationPath' is not on disk: the restored dependency cache does not contain this tree. Re-run without a cache hit, or cache the per-target build roots (see the 'path' list in .github/actions/build-deps/action.yml)."
    }

    if ( [System.IO.Path]::GetExtension($Uri) -eq '.git' ) {
        $Params = @{
            Uri = $Uri
            Commit = $Hash
            Path = $DestinationPath
        }

        if ( $Branch -ne "" ) {
            $Params += @{Branch = $Branch}
        }

        if ( $PullRequest -ne "" ) {
            $Params += @{PullRequest = $PullRequest}
        }

        if ( ! ( $script:SkipUnpack ) ) {
            Invoke-GitCheckout  @Params
        }
    } else {
        $File = [System.IO.Path]::GetFileName($Uri)

        # Keep the archive in a root shared by all targets (Setup-Host), so building x86 and x64
        # - in parallel or not - downloads each archive once instead of once per architecture.
        if ( $script:DownloadRoot -and ! ( Test-Path $script:DownloadRoot ) ) {
            New-Item -ItemType Directory -Force -Path $script:DownloadRoot | Out-Null
        }
        $LocalFile = if ( $script:DownloadRoot ) { Join-Path $script:DownloadRoot $File } else { $File }

        if ( $Hash -eq "") {
            throw "No checksum file for ${File} supplied."
        } elseif ( ! ( Test-Path $Hash ) ) {
            throw "Checksum file for ${File} not found."
        }

        $Params = @{
            Uri = $Uri
            HashFile = $Hash
            Resume = $true
            OutFile = $LocalFile
        }

        if ( Test-Path $LocalFile ) {
            $Params += @{ CheckExisting = $true }
        }

        Invoke-SafeWebRequest @Params

        if ( ! ( $script:SkipUnpack -or $script:SkipAll ) ) {
            Expand-ArchiveExt -Path $LocalFile -DestinationPath $DestinationPath -Force
        }
    }
}
