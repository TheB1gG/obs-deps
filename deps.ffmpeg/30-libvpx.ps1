param(
    [string] $Name = 'libvpx',
    [string] $Version = '1.17.0',
    [string] $Uri = 'https://github.com/webmproject/libvpx/archive/refs/tags/v1.17.0.zip',
    [string] $Hash = "${PSScriptRoot}/checksums/v1.17.0.zip.sha256",
    [array] $Targets = @('x64', 'arm64'),
    # 0001 (crosscompile-win-dll) and 0002 (force-pthread-shim) only apply to the MSYS2/cross
    # build path of the .zsh scripts. 0003 (x86_abi_support.asm: .rdata for win32/win64) is
    # upstream as of 1.17.0, so it is no longer carried here.
    [array] $Patches = @()
)

function Setup {
    Setup-Dependency -Uri $Uri -Hash $Hash -DestinationPath "."

    if ( ! ( $SkipAll -or $SkipDeps ) ) {
        Invoke-External pacman.exe -S --noconfirm --needed --noprogressbar nasm
        Invoke-External pacman.exe -S --noconfirm --needed --noprogressbar make
        Invoke-External pacman.exe -S --noconfirm --needed --noprogressbar diffutils
    }
}

function Clean {
    Set-Location "${Name}-${Version}"
    if ( Test-Path "build_${Target}" ) {
        Log-Information "Clean build directory (${Target})"
        Remove-Item -Path "build_${Target}" -Recurse -Force
    }
}

function Patch {
    Log-Information "Patch (${Target})"
    Set-Location "${Name}-${Version}"

    $Patches | ForEach-Object {
        $Params = $_
        Safe-Patch @Params
    }
}

function Configure {
    Log-Information "Configure (${Target})"
    Set-Location "${Name}-${Version}"

    # libvpx generates its own Visual Studio projects, and the PlatformToolset it writes into them
    # is taken from the third field of the configure target: vs17 -> v143, vs18 -> v145 (1.14.1
    # mapped vs17 to v145, 1.17.0 corrected that). The generated projects also enable
    # WholeProgramOptimization (/GL), so their toolset has to be the one the rest of the dependency
    # tree is built with: /GL bitcode of two MSVC versions cannot be combined, and the FFmpeg link
    # fails with "fatal error C1047: ... created by a different version of the compiler" followed
    # by "LNK1257: code generation failed".
    $VSVersion = ( Find-VisualStudio ).InstallationVersion
    $VsTarget = if ( [int] ( ( $VSVersion -split '\.' )[0] ) -ge 18 ) { 'vs18' } else { 'vs17' }

    $BuildTargets = @{
        x64 = "x86_64-win64-${VsTarget}"
        x86 = "x86-win32-${VsTarget}"
        arm64 = "arm64-win64-${VsTarget}-clangcl"
    }

    New-Item -ItemType Directory -Force "build_${Target}" > $null

    $ConfigureCommand = @(
        'bash'
        '../configure'
        ('--prefix="' + $($script:ConfigData.OutputPath -replace '([A-Fa-f]):','/$1' -replace '\\','/') + '"')
        ('--target=' + $($BuildTargets[$Target]))
        '--enable-runtime-cpu-detect'
        $(if ( $Target -eq 'arm64' ) { '--disable-neon_dotprod --disable-neon_i8mm' })
        '--enable-vp8'
        '--enable-vp9'
        '--enable-vp9-highbitdepth'
        '--enable-static'
        '--enable-multithread'
        '--enable-pic'
        '--enable-realtime-only'
        '--disable-tools'
        '--disable-docs'
        '--disable-examples'
        '--disable-install-bins'
        '--disable-install-docs'
        '--disable-unit-tests'
        $(if ( $script:Shared ) { '--enable-shared' } else { '--disable-shared' })
        $(if ( $Configuration -eq 'Debug' ) { '--enable-debug' })
    )

    $Params = @{
        BasePath = (Get-Location | Convert-Path)
        BuildPath = "build_${Target}"
        BuildCommand = $($ConfigureCommand -join ' ')
        Target = $Target
    }

    $Backup = @{
        MSYS2_PATH_TYPE = $env:MSYS2_PATH_TYPE
    }
    $env:MSYS2_PATH_TYPE = 'inherit'
    Invoke-DevShell @Params
    $Backup.GetEnumerator() | ForEach-Object { Set-Item -Path "env:\$($_.Key)" -Value $_.Value }
}

function Build {
    Log-Information "Build (${Target})"
    Set-Location "${Name}-${Version}"

    $MakeCommand = "make -j${env:NUMBER_OF_PROCESSORS}"

    # Configure picked the configure target whose toolset matches the Visual Studio instance this
    # tree is built with, so the projects libvpx generates (vpx.vcxproj, vpxrc.vcxproj) carry /GL
    # bitcode of the same compiler as everything else and can be linked into FFmpeg, which links
    # with -LTCG. See the comment in Configure - nothing has to be patched here.
    $BuildCommand = $MakeCommand

    $Params = @{
        BasePath = (Get-Location | Convert-Path)
        BuildPath = "build_${Target}"
        BuildCommand = $BuildCommand
        Target = $Target
    }

    $Backup = @{
        MSYS2_PATH_TYPE = $env:MSYS2_PATH_TYPE
        VERBOSE = $env:VERBOSE
    }
    $env:MSYS2_PATH_TYPE = 'inherit'
    $env:VERBOSE = $(if ( $VerbosePreference -eq 'Continue' ) { '1' })
    Invoke-DevShell @Params
    $Backup.GetEnumerator() | ForEach-Object { Set-Item -Path "env:\$($_.Key)" -Value $_.Value }
}

function Install {
    Log-Information "Install (${Target})"
    Set-Location "${Name}-${Version}"

    $Params = @{
        BasePath = (Get-Location | Convert-Path)
        BuildPath = "build_${Target}"
        BuildCommand = "make install"
        Target = $Target
    }

    $Backup = @{
        MSYS2_PATH_TYPE = $env:MSYS2_PATH_TYPE
        VERBOSE = $env:VERBOSE
    }
    $env:MSYS2_PATH_TYPE = 'inherit'
    $env:VERBOSE = $(if ( $VerbosePreference -eq 'Continue' ) { '1' })
    Invoke-DevShell @Params
    $Backup.GetEnumerator() | ForEach-Object { Set-Item -Path "env:\$($_.Key)" -Value $_.Value }
}

function Fixup {
    Log-Information "Fixup (${Target})"
    Set-Location "${Name}-${Version}"

    Get-ChildItem "$($script:ConfigData.OutputPath)/lib" -Recurse -Filter 'vpxmd.lib' | Move-Item -Destination "$($script:ConfigData.OutputPath)/lib/vpx.lib" -Force
    Remove-Item -Force -Recurse "$($script:ConfigData.OutputPath)/lib/${Target}" -ErrorAction SilentlyContinue
}
