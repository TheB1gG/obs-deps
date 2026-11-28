param(
    [string] $Name = 'lame',
    [string] $Version = '4.0',
    [string] $Uri = 'https://downloads.sourceforge.net/project/lame/lame/4.0/lame-4.0.tar.gz',
    [string] $Hash = "${PSScriptRoot}/checksums/lame-4.0.tar.gz.win.sha256",
    [array] $Targets = @('x64', 'arm64'),
    [array] $Patches = @(
        @{
            PatchFile = "${PSScriptRoot}/patches/lame/0001-fix-nmake-64-bit-builds.patch"
            HashSum = "0772e07d3d0c484d281e3bfdb4f93e81adf303623fe57d955b98196795725f39"
        },
        @{
            PatchFile = "${PSScriptRoot}/patches/lame/0002-drop-mpglib-sources-from-nmake-build.patch"
            HashSum = "0a25c92feb31f6f6e141bd03601ec24f641c1a83dfea5185f1719376147bebdc"
        }
    )
)

function Setup {
    Setup-Dependency -Uri $Uri -Hash $Hash -DestinationPath .
    Invoke-External tar -xf "${Name}-${Version}.tar"
}

function Clean {
    Set-Location "${Name}-${Version}"

    Get-ChildItem -Recurse -Include 'lame.exe','mp3x.exe','mp3rtp.exe' | Remove-Item
    Get-ChildItem -Recurse -Include 'libmp3lame.*','libmp3lame-static.lib','lame_enc.dll' | Remove-Item
    Get-ChildItem -Recurse -Include 'lame.pdb','icl.pch' | Remove-Item
    Get-ChildItem -Recurse -Include '*.obj','*.res' | Remove-Item
}

function Patch {
    Log-Information "Patch (${Target})"
    Set-Location "${Name}-${Version}"

    $Patches | ForEach-Object {
        $Params = $_
        Safe-Patch @Params
    }
}

function Build {
    Log-Information "Build (${Target})"
    Set-Location "${Name}-${Version}"

    $BuildMachines = @{
        x64 = 'x64'
        x86 = 'I686'
        arm64 = 'arm64'
    }

    # Only the static library is built: OBS consumes just that (Install copies
    # output/libmp3lame-static.lib), and the frontend executables need the mpglib decoder sources
    # that lame 4.0 no longer ships - see patches/lame/0002-drop-mpglib-sources-from-nmake-build.
    # config.h is asked for first: Makefile.MSVC generates it with "config.h : configMS.h"
    # (copy configMS.h config.h), but only the frontend/library-link targets list it as a
    # dependency - "$(T_LIB_STATIC) : target_directory lib" does not, so a fresh tree that builds
    # just the library dies on the sources' "#ifdef HAVE_CONFIG_H / #include "config.h"".
    $Params = @{
        BasePath = (Get-Location | Convert-Path)
        BuildPath = "."
        BuildCommand = "nmake -f Makefile.MSVC MACHINE=/machine:$($BuildMachines[$Target]) MMX=NO COMP=MS ASM=NO MSVCVER=Win64 config.h libmp3lame-static.lib"
        Target = $Target
    }

    if ( $Target -eq 'x86' ) {
        $Params += @{
            HostArchitecture = $Target
        }
    }

    Invoke-DevShell @Params
}

function Install {
    Log-Information "Install (${Target})"
    Set-Location "${Name}-${Version}"

    $Params = @{
        ErrorAction = "SilentlyContinue"
        Path = @(
            "$($ConfigData.OutputPath)/include/lame"
            "$($ConfigData.OutputPath)/lib"
        )
        ItemType = "Directory"
        Force = $true
    }

    New-Item @Params *> $null

    $Items = @(
        @{
            Path = "include/lame.h"
            Destination = "$($ConfigData.OutputPath)/include/lame"
            Recurse = $true
            Force = $true
        },
        @{
            Path = "output/libmp3lame-static.lib"
            Destination = "$($ConfigData.OutputPath)/lib/mp3lame.lib"
            Recurse = $true
            Force = $true
        }
    )

    $Items | ForEach-Object {
        $Item = $_
        Log-Output ('{0} => {1}' -f ($Item.Path -join ", "), $Item.Destination)
        Copy-Item @Item
    }
}
