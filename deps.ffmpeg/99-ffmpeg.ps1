param(
    [string] $Name = 'FFmpeg',
    [string] $Version = '9.1',
    [string] $Uri = 'https://github.com/FFmpeg/FFmpeg.git',
    [string] $Hash = "9d106a4c5a139fac2a62c349817017191217a9d8",
    [array] $Targets = @('x64', 'arm64'),
    [array] $Patches = @(
        @{
            PatchFile = "${PSScriptRoot}/patches/FFmpeg/0001-flvdec-handle-unknown-Windows.patch"
            HashSum = "89a7d822d85dd369d8bffa6eb6228df200eaa40732084632a553bad861b729c4"
        }
        @{
            PatchFile = "${PSScriptRoot}/patches/FFmpeg/0002-libaomenc-presets-Windows.patch"
            HashSum = "523da9b87650b1f6fdce1d36647ca2694f1d4e2fbee25b8ac39af96f8a892686"
        }
        # FFmpeg 9.1 made test_ld() treat link output containing LNK4044 as a failed probe.
        # FFmpeg forwards a dependency's pkg-config cflags to the link test, and x264.pc
        # (-DX264_API_IMPORTS) and SvtAv1Enc.pc (-DRTC_BUILD=0, Cflags.private -UEB_DLL) carry
        # preprocessor flags, which MSVC's link.exe reports as LNK4044 while exiting 0 - every
        # x264 and svt-av1 probe then fails ("ERROR: SvtAv1Enc >= 0.9.0 not found using
        # pkg-config"). 8.1.3 has no such check. Windows-only: GNU ld and the macOS linker
        # accept -D/-I on the link line without complaining.
        @{
            PatchFile = "${PSScriptRoot}/patches/FFmpeg/0003-configure-msvc-link-probe-Windows.patch"
            HashSum = "de2d33a9cf355c84384d7af636cea5da3f354d0382496a2d11f2b918b6eed4a8"
        }
        # Matroska stores every timestamp as an integer multiple of Info/TimecodeScale, whose
        # de-facto value of 1 ms quantises each frame to a whole millisecond: a 60000/1001 fps
        # frame (16666.666.. us) is written as 16 or 17 ms, so container timestamps drift up to
        # 0.5 ms from the ones the encoder was given and the frame deltas jitter. Mux Matroska
        # and WebM with a 10 us timebase instead, which bounds that error by 5 us. The WebM
        # container guidelines recommend the 1 ms value with a SHOULD (not a MUST) and motivate it
        # with the signed 16 bit range available to a Block's timestamp relative to its Cluster;
        # that range is preserved here by capping the cluster length at INT16_MAX ticks (~327 ms
        # at this scale), so only the literal value of the element departs from the recommendation.
        @{
            PatchFile = "${PSScriptRoot}/patches/FFmpeg/0004-matroska-webm-10us-timecode-scale-Windows.patch"
            HashSum = "1755015b315ca6539c736883ab195edf25aaf01615d804de737e9fcff4921aed"
        }
    )
)

function Setup {
    Setup-Dependency -Uri $Uri -Hash $Hash -DestinationPath $Path

    if ( ! ( $SkipAll -or $SkipDeps ) ) {
        Invoke-External pacman.exe -S --noconfirm --needed --noprogressbar nasm
        Invoke-External pacman.exe -S --noconfirm --needed --noprogressbar make
        Invoke-External pacman.exe -S --noconfirm --needed --noprogressbar perl
        Invoke-External pacman.exe -S --noconfirm --needed --noprogressbar gcc
        Invoke-External pacman.exe -S --noconfirm --needed --noprogressbar pkgconf
    }
}

function Clean {
    Set-Location $Path

    if ( Test-Path "build_${Target}" ) {
        Log-Information "Clean build directory (${Target})"
        Remove-Item -Path "build_${Target}" -Recurse -Force
    }
}

function Patch {
    Log-Information "Patch (${Target})"
    Set-Location $Path

    $Patches | ForEach-Object {
        $Params = $_
        Safe-Patch @Params
    }
}

function Configure {
    Log-Information "Configure (${Target})"
    Set-Location $Path

    $TargetArch = @{
        x64 = 'x86_64'
        x86 = 'x86'
        arm64 = 'arm64'
    }

    New-Item -ItemType Directory -Force "build_${Target}" > $null

    $ConfigureCommand = @(
        'bash'
        '../configure'
        ('--prefix="' + $($script:ConfigData.OutputPath -replace '([A-Fa-f]):','/$1' -replace '\\','/') + '"')
        ('--arch=' + $($TargetArch[$Target]))
        $(if ( $Target -ne $script:HostArchitecture ) { '--enable-cross-compile' })
        '--toolchain=msvc'
        ('--extra-cflags=' + "'-D_WINDLL -MD -D_WIN32_WINNT=0x0A00" + $(if ( $Target -eq 'arm64' ) { ' -D__ARM_PCS_VFP' }) + "'")
        ('--extra-cxxflags=' + "'-MD -D_WIN32_WINNT=0x0A00'")
        ('--extra-ldflags=' + "'-APPCONTAINER:NO -MACHINE:${Target} -DEBUG" +
            $(if ( $Configuration -match '(Release|RelWithDebInfo|MinSizeRel)' ) { ' -OPT:REF -OPT:ICF -LTCG -INCREMENTAL:NO' }) + "'")
        $(if ( $Target -eq 'arm64' ) { '--as=armasm64.exe','--cpu=armv8' })
        '--pkg-config=pkg-config'
        $(if ( $Target -ne 'x86' ) { '--target-os=win64' } else { '--target-os=win32' })
        $(if ( $Target -eq 'x64' ) { '--enable-libaom' })
        $(if ( $Target -eq 'x64' ) { '--enable-libsvtav1' })
        '--enable-libtheora'
        '--enable-libmp3lame'
        '--enable-w32threads'
        '--enable-version3'
        '--enable-gpl'
        '--enable-libx264'
        $(if ( $Target -eq 'x64' ) { '--enable-libx265' })
        '--enable-libopus'
        '--enable-libvorbis'
        '--enable-libvpx'
        '--enable-librist'
        '--enable-libsrt'
        '--enable-shared'
        '--enable-zlib'
        '--disable-static'
        '--disable-libjack'
        '--disable-indev=jack'
        '--disable-sdl2'
        '--disable-doc'
        $(if ( ! $script:Shared ) { ('--pkg-config-flags=' + "'--static'") })
        $(if ( $Configuration -eq 'Debug' ) { '--enable-debug' } else { '--disable-debug' })
        $(if ( $Configuration -eq 'RelWithDebInfo' ) { '--disable-stripping' })
    )

    $Params = @{
        BasePath = (Get-Location | Convert-Path)
        BuildPath = "build_${Target}"
        BuildCommand = $($ConfigureCommand -join ' ')
        Target = $Target
    }

    $Backup = @{
        CFLAGS = $env:CFLAGS
        CXXFLAGS = $env:CXXFLAGS
        PKG_CONFIG_LIBDIR = $env:PKG_CONFIG_LIBDIR
        LDFLAGS = $env:LDFLAGS
        MSYS2_PATH_TYPE = $env:MSYS2_PATH_TYPE
        PATH = $env:PATH
    }
    $env:CFLAGS = "$($script:CFlags) -I$($script:ConfigData.OutputPath -replace '([A-Fa-f]):','/$1' -replace '\\','/')/include"
    $env:CXXFLAGS = "$($script:CxxFlags) -I$($script:ConfigData.OutputPath -replace '([A-Fa-f]):','/$1' -replace '\\','/')/include"
    $env:PKG_CONFIG_LIBDIR = "$($script:ConfigData.OutputPath -replace '([A-Fa-f]):','/$1' -replace '\\','/')/lib/pkgconfig"
    $env:LDFLAGS = "-LIBPATH:$($script:ConfigData.OutputPath -replace '([A-Fa-f]):','/$1' -replace '\\','/')/lib"
    $env:PATH = "$($script:WorkRoot -replace '([A-Fa-f]):','/$1' -replace '\\','/')/gas-preprocessor;${Env:PATH})"
    $env:MSYS2_PATH_TYPE = 'inherit'
    Invoke-DevShell @Params
    $Backup.GetEnumerator() | ForEach-Object { Set-Item -Path "env:\$($_.Key)" -Value $_.Value }
    ($(Get-Content build_${Target}\config.h) -replace '[^\x20-\x7D]+', '') | Set-Content -Path build_${Target}\config.h
}

function Build {
    Log-Information "Build (${Target})"
    Set-Location $Path

    $Params = @{
        BasePath = (Get-Location | Convert-Path)
        BuildPath = "build_${Target}"
        BuildCommand = "make -j${env:NUMBER_OF_PROCESSORS}"
        Target = $Target
    }

    $Backup = @{
        MSYS2_PATH_TYPE = $env:MSYS2_PATH_TYPE
        VERBOSE = $env:VERBOSE
        PATH = $env:PATH
    }
    $env:MSYS2_PATH_TYPE = 'inherit'
    $env:VERBOSE = $(if ( $VerbosePreference -eq 'Continue' ) { '1' })
    $env:PATH = "$($script:WorkRoot -replace '([A-Fa-f]):','/$1' -replace '\\','/')/gas-preprocessor;${Env:PATH})"
    Invoke-DevShell @Params
    $Backup.GetEnumerator() | ForEach-Object { Set-Item -Path "env:\$($_.Key)" -Value $_.Value }
}

function Install {
    Log-Information "Install (${Target})"
    Set-Location $Path

    $Params = @{
        BasePath = (Get-Location | Convert-Path)
        BuildPath = "build_${Target}"
        BuildCommand = "make -r install"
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

    Push-Location "build_${Target}"
    Copy-Item 'ffmpeg_g.exe','ffprobe_g.exe' "$($script:ConfigData.OutputPath)/bin"
    Get-ChildItem -Path '.' -Filter '*.pdb' -Recurse | Copy-Item -Destination "$($script:ConfigData.OutputPath)/bin"
    Pop-Location
}
