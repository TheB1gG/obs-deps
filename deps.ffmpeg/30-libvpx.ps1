param(
    [string] $Name = 'libvpx',
    [string] $Version = '1.14.1',
    [string] $Uri = 'https://github.com/webmproject/libvpx/archive/refs/tags/v1.14.1.zip',
    [string] $Hash = "${PSScriptRoot}/checksums/v1.14.1.zip.sha256",
    [array] $Targets = @('x64', 'arm64'),
    [array] $Patches = @(
        @{
            PatchFile = "${PSScriptRoot}/patches/libvpx/0003-x86_abi_support.asm-use-.rdata-for-win32win64.patch"
            HashSum = "f80ea0fd7988529388960a61b08cdf69692ec5a02e27cdf1416d6304091f5301"
        }
    )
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

    $BuildTargets = @{
        x64 = 'x86_64-win64-vs17'
        x86 = 'x86-win32-vs17'
        arm64 = 'arm64-win64-vs17-clangcl'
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

    # libvpx generates its own Visual Studio projects (vpx.vcxproj, vpxrc.vcxproj) with a
    # PlatformToolset derived from the configure target (x86_64-win64-vs17 -> v143), and MSBuild
    # resolves v143 to a Visual Studio 2022 (14.4x) toolset even when a newer instance was
    # selected for this build. Those generated projects also enable WholeProgramOptimization
    # (/GL), so vpx.lib carries /GL (LTCG) bitcode of the older compiler while the rest of the
    # tree - including lame, which is built with /GL through the dev shell - uses the selected
    # instance. FFmpeg links with -LTCG and LTCG refuses to combine bitcode of two MSVC
    # versions, which fails the FFmpeg link with:
    #   fatal error C1047: The object or library file '...mp3lame.lib' was created by a
    #   different version of the compiler than other objects like '...vpx.lib'
    #   LINK : fatal error LNK1257: code generation failed
    # Generate the projects first, rewrite them to the toolset of the instance that is used for
    # the whole tree, then run the actual build. On Visual Studio 2022 nothing changes.
    $VSVersion = ( Find-VisualStudio ).InstallationVersion
    $PlatformToolset = switch ( [int] ( ( $VSVersion -split '\.' )[0] ) ) {
        17 { 'v143' }
        18 { 'v145' }
        default { 'v143' }
    }

    $BuildCommand = $MakeCommand

    if ( $PlatformToolset -ne 'v143' ) {
        # build/make/gen_msvs_vcxproj.sh maps the configure target (x86_64-win64-vs17) to
        # "PlatformToolset v143" when it writes the project files, and it does that on every
        # make run - rewriting the generated .vcxproj files would just be undone. Patch the
        # generator in the source tree instead, then build.
        $Generator = '../build/make/gen_msvs_vcxproj.sh'
        $Pattern = 'tag_content PlatformToolset v143'
        $Replacement = "tag_content PlatformToolset ${PlatformToolset}"

        Log-Information "Rewriting generated project toolset v143 -> ${PlatformToolset} (Visual Studio ${VSVersion})"

        # Invoke-DevShell expands this into "& ${BuildCommand}", so it must start with a command
        # name (a parenthesized expression would be evaluated and its output invoked). Paths and
        # the replacement pair are built by concatenating single-quoted segments, which keeps
        # PowerShell from expanding the pipeline variable "$_" while this string is composed.
        # The patched copy is written next to the generator and moved over it afterwards: reading
        # and writing the same file inside one pipeline fails with a sharing violation.
        $BuildCommand = 'Get-Content ' + "'${Generator}'" + ' -Raw | ForEach-Object { $_ -replace ' +
            "'${Pattern}', '${Replacement}'" +
            ' } | Set-Content ' + "'${Generator}.obs'" + ' -NoNewline; Move-Item ' +
            "'${Generator}.obs' '${Generator}'" + ' -Force && ' + $MakeCommand
    }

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
