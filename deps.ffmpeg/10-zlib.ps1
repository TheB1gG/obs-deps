param(
    [string] $Name = 'zlib',
    [string] $Version = '1.4',
    [string] $Uri = 'https://github.com/madler/zlib.git',
    [string] $Hash = "dd9d5c2d62b52e8acb0e678de5768087eedce914",
    # 0001-fix-unistd-detection.patch is gone: it patched zconf.h.cmakein, which 1.3.2 removed,
    # and zconf.h.in of 1.4 already uses the numeric "#if HAVE_UNISTD_H-0" form the patch added.
    [array] $Patches = @(),
    [array] $Targets = @('x64', 'arm64')
)

function Setup {
    Setup-Dependency -Uri $Uri -Hash $Hash -DestinationPath $Path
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

    # zlib 1.4 dropped the Z_HAVE_UNISTD_H cache option: zconf.h.in tests "#if HAVE_UNISTD_H-0"
    # numerically now, which is what the removed patch used to arrange.
    $Options = @(
        $CmakeOptions
    )

    Invoke-External cmake -S . -B "build_${Target}" @Options
}

function Build {
    Log-Information "Build (${Target})"
    Set-Location $Path

    $Options = @(
        '--build', "build_${Target}"
        '--config', $Configuration
    )

    if ( $VerbosePreference -eq 'Continue' ) {
        $Options += '--verbose'
    }

    $Options += @($CmakePostfix)

    Invoke-External cmake @Options
}

function Install {
    Log-Information "Install (${Target})"
    Set-Location $Path

    $Options = @(
        '--install', "build_${Target}"
        '--config', $Configuration
    )

    if ( $Configuration -match "(Release|MinSizeRel)" ) {
        $Options += '--strip'
    }

    Invoke-External cmake @Options

    # zlib 1.4 ships a zlib.pc with a hardcoded "Libs: ... -lz", which is the Unix name of
    # the library. On MSVC the shared import library it installs is "libz.lib" (CMakeLists
    # sets OUTPUT_NAME libz for MSVC), and cl maps "-l<name>" to "/defaultlib:<name>.lib",
    # so "-lz" asks for a file named z.lib that does not exist. FFmpeg resolves zlib
    # through pkg-config and its configure then aborts with "ERROR: zlib requested but not
    # found". 1.3.1 was consistent here (zlib.lib plus "-lzlib"), so name the library that
    # is actually installed. The macOS and Linux paths keep "-lz", which is correct there.
    $PcFile = Join-Path $script:ConfigData.OutputPath 'lib/pkgconfig/zlib.pc'
    if ( Test-Path $PcFile ) {
        $Pc = Get-Content $PcFile -Raw
        if ( $Pc -match '(?m)^Libs:.*-lz(\s|$)' ) {
            $Pc = $Pc -replace '(?m)^(Libs:.*)-lz(\s|$)', '$1-llibz$2'
            Set-Content -Path $PcFile -Value $Pc -NoNewline
            Log-Information "Fixed zlib.pc import library name (-lz -> -llibz, MSVC)"
        }
        elseif ( $Pc -notmatch '-llibz' ) {
            throw "zlib.pc contains neither -lz nor -llibz: ${PcFile}"
        }
    }
}

