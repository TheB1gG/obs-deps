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
