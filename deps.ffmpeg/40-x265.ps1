param(
    [string] $Name = 'x265',
    [string] $Version = '4.4',
    [string] $Uri = 'https://github.com/multicorewareinc/x265.git',
    [string] $Hash = '8a37c0476b0399002f45c371bfafaea1c3176838',
    [array] $Targets = @('x64'),
    [switch] $ForceShared = $true
)

function Setup {
    Setup-Dependency -Uri $Uri -Hash $Hash -DestinationPath $Path
}

function Patch {
    Log-Information "Patch (${Target})"
    Set-Location $Path

    # Apply whole-archive patch inline (avoids line-ending issues with patch files on Windows)
    $CMakeFile = "source/CMakeLists.txt"
    $content = Get-Content $CMakeFile -Raw

    $oldText = @'
    if(EXTRA_LIB)
        target_link_libraries(x265-shared ${EXTRA_LIB})
    endif()
'@

    $newText = @'
    if(EXTRA_LIB_DIR10 OR EXTRA_LIB_DIR12)
        # Resolve satellite static library paths and link with whole-archive
        if(MSVC)
            # For MSVC: copy satellite libs into build dir with unique names,
            # then reference by basename to avoid VS generator path mangling.
            if(EXTRA_LIB_DIR10)
                get_filename_component(_abs_lib_10 "${EXTRA_LIB_DIR10}/Release/x265-static.lib" ABSOLUTE)
                add_custom_command(TARGET x265-shared PRE_LINK
                    COMMAND ${CMAKE_COMMAND} -E copy_if_different "${_abs_lib_10}" "${CMAKE_CURRENT_BINARY_DIR}/x265-10bit.lib"
                    COMMENT "Copying 10-bit satellite lib"
                )
                list(APPEND LINKER_OPTIONS "/WHOLEARCHIVE:x265-10bit.lib")
            endif()
            if(EXTRA_LIB_DIR12)
                get_filename_component(_abs_lib_12 "${EXTRA_LIB_DIR12}/Release/x265-static.lib" ABSOLUTE)
                add_custom_command(TARGET x265-shared PRE_LINK
                    COMMAND ${CMAKE_COMMAND} -E copy_if_different "${_abs_lib_12}" "${CMAKE_CURRENT_BINARY_DIR}/x265-12bit.lib"
                    COMMENT "Copying 12-bit satellite lib"
                )
                list(APPEND LINKER_OPTIONS "/WHOLEARCHIVE:x265-12bit.lib")
            endif()
        else()
            # Non-MSVC: use absolute paths directly (force_load / whole-archive handle them fine)
            if(EXTRA_LIB_DIR10)
                set(_satellite_lib_10 "${EXTRA_LIB_DIR10}/libx265.a")
            endif()
            if(EXTRA_LIB_DIR12)
                set(_satellite_lib_12 "${EXTRA_LIB_DIR12}/libx265.a")
            endif()

            set(_satellite_libs "")
            if(_satellite_lib_10)
                list(APPEND _satellite_libs "${_satellite_lib_10}")
            endif()
            if(_satellite_lib_12)
                list(APPEND _satellite_libs "${_satellite_lib_12}")
            endif()

            if(APPLE)
                foreach(_extra_lib ${_satellite_libs})
                    list(APPEND LINKER_OPTIONS "-Wl,-force_load,${_extra_lib}")
                endforeach()
            else()
                list(APPEND LINKER_OPTIONS "-Wl,--whole-archive")
                list(APPEND LINKER_OPTIONS ${_satellite_libs})
                list(APPEND LINKER_OPTIONS "-Wl,--no-whole-archive")
            endif()
        endif()
    endif()
'@

    if ($content -match [regex]::Escape($oldText)) {
        $content = $content.Replace($oldText, $newText)
        Set-Content -Path $CMakeFile -Value $content -NoNewline
        Log-Information "Applied whole-archive patch to CMakeLists.txt"
    } else {
        # Try with normalized line endings
        $oldNorm = $oldText -replace "`r`n", "`n"
        $newNorm = $newText -replace "`r`n", "`n"
        $contentNorm = $content -replace "`r`n", "`n"
        if ($contentNorm -match [regex]::Escape($oldNorm)) {
            $contentNorm = $contentNorm.Replace($oldNorm, $newNorm)
            Set-Content -Path $CMakeFile -Value $contentNorm -NoNewline
            Log-Information "Applied whole-archive patch to CMakeLists.txt (normalized)"
        } else {
            Log-Warning "Could not find pattern to patch in CMakeLists.txt - skipping"
        }
    }

    # Apply live-RC-reconfig patch inline (avoids line-ending issues with patch files on Windows)
    # Encoder::configure() is called twice: at open (api.cpp, m_param still NULL - the original
    # "this->m_param = p;" first assigns it) and from x265_encoder_reconfig with the "latest param"
    # block (m_latestParam). On reconfig, swapping m_param to that block orphans the open-time block
    # that RateControl holds a pointer to - mid-stream RC reconfigs never reach the rate control, and
    # the frame-boundary sync x265_copy_params(m_param, m_latestParam) degenerates into a self-copy.
    # Copy into the stable block instead so rc.* changes take effect at the next frame boundary.
    $EncoderFile = "source/encoder/encoder.cpp"
    $content = Get-Content $EncoderFile -Raw

    $oldText = @'
void Encoder::configure(x265_param *p)
{
    this->m_param = p;
    if (p->bAnalysisType == AVC_INFO)
'@

    $newText = @'
void Encoder::configure(x265_param *p)
{
    /* Keep m_param pointing at the original param block for the lifetime of the encoder:
     * RateControl captured a pointer to that block at open time ("new RateControl(*m_param, this)")
     * and reads rc.* from it on every frame; reconfigureRC() rebuilds its VBV state from
     * m_param->rc.vbv* when an RC reconfig lands. The original code swapped m_param to p - the
     * reconfig block passed in by x265_encoder_reconfig (m_latestParam) - orphaning that copy:
     * mid-stream rate-control reconfigs landed in m_latestParam while rate control kept reading
     * stale values from the open-time block forever, and the frame-boundary sync
     * x265_copy_params(m_param, m_latestParam) degenerated into a self-copy. Copy the new values
     * into the stable block instead so both views stay consistent. */
    if (!m_param)
        this->m_param = p;            /* first call (open): adopt the passed-in block */
    else if (m_param != p)
        x265_copy_params(m_param, p); /* reconfig: fold new values into the stable block */
    p = m_param;
    if (p->bAnalysisType == AVC_INFO)
'@

    if ($content -match [regex]::Escape($oldText)) {
        $content = $content.Replace($oldText, $newText)
        Set-Content -Path $EncoderFile -Value $content -NoNewline
        Log-Information "Applied live-RC-reconfig patch to encoder.cpp"
    } else {
        # Try with normalized line endings
        $oldNorm = $oldText -replace "`r`n", "`n"
        $newNorm = $newText -replace "`r`n", "`n"
        $contentNorm = $content -replace "`r`n", "`n"
        if ($contentNorm -match [regex]::Escape($oldNorm)) {
            $contentNorm = $contentNorm.Replace($oldNorm, $newNorm)
            Set-Content -Path $EncoderFile -Value $contentNorm -NoNewline
            Log-Information "Applied live-RC-reconfig patch to encoder.cpp (normalized)"
        } else {
            Log-Warning "Could not find pattern to patch in encoder.cpp - skipping"
        }
    }
}

function Clean {
    Set-Location $Path
    foreach ( $Dir in @("build_${Target}", "build_10bit_${Target}", "build_12bit_${Target}") ) {
        if ( Test-Path $Dir ) {
            Log-Information "Clean build directory (${Dir})"
            Remove-Item -Path $Dir -Recurse -Force
        }
    }
}

function Configure {
    Log-Information "Configure (${Target})"
    Set-Location $Path

    if ( $ForceShared -and ( $script:Shared -eq $false ) ) {
        $Shared = $true
    } else {
        $Shared = $script:Shared.isPresent
    }

    $OnOff = @('OFF', 'ON')
    $CommonOptions = @(
        $CmakeOptions
        '-DENABLE_CLI:BOOL=OFF'
        '-DENABLE_TESTING:BOOL=OFF'
        '-DCMAKE_POSITION_INDEPENDENT_CODE:BOOL=ON'
    )

    # 10-bit static library (namespaced symbols, no C API export)
    Log-Information "Configure x265 10-bit static (${Target})"
    $Options10 = @(
        $CommonOptions
        '-DBUILD_SHARED_LIBS:BOOL=OFF'
        '-DENABLE_SHARED:BOOL=OFF'
        '-DHIGH_BIT_DEPTH:BOOL=ON'
        '-DEXPORT_C_API:BOOL=OFF'
    )
    Invoke-External cmake -S source -B "build_10bit_${Target}" @Options10

    # 12-bit static library (namespaced symbols, no C API export)
    Log-Information "Configure x265 12-bit static (${Target})"
    $Options12 = @(
        $CommonOptions
        '-DBUILD_SHARED_LIBS:BOOL=OFF'
        '-DENABLE_SHARED:BOOL=OFF'
        '-DHIGH_BIT_DEPTH:BOOL=ON'
        '-DMAIN12:BOOL=ON'
        '-DEXPORT_C_API:BOOL=OFF'
    )
    Invoke-External cmake -S source -B "build_12bit_${Target}" @Options12

    # Main shared library (8-bit C API + linked 10/12-bit for x265_api_get dispatch)
    Log-Information "Configure x265 main shared (${Target})"
    $cwd = (Get-Location).ProviderPath

    $OptionsMain = @(
        $CommonOptions
        "-DBUILD_SHARED_LIBS:BOOL=$($OnOff[$Shared])"
        '-DEXTRA_LIB=1'
        "-DEXTRA_LIB_DIR10=${cwd}/build_10bit_${Target}"
        "-DEXTRA_LIB_DIR12=${cwd}/build_12bit_${Target}"
        '-DLINKED_10BIT:BOOL=ON'
        '-DLINKED_12BIT:BOOL=ON'
    )
    Invoke-External cmake -S source -B "build_${Target}" @OptionsMain
}

function Build {
    Log-Information "Build (${Target})"
    Set-Location $Path

    $CommonBuildOpts = @('--config', $Configuration)
    if ( $VerbosePreference -eq 'Continue' ) {
        $CommonBuildOpts += '--verbose'
    }

    # NUMBER_OF_PROCESSORS, not [Environment]::ProcessorCount: the latter reflects the current
    # process affinity mask, which is frequently reduced in developer shells and CI wrappers.
    $TotalJobs = [int] $(if ( $env:CMAKE_BUILD_PARALLEL_LEVEL ) { $env:CMAKE_BUILD_PARALLEL_LEVEL }
        elseif ( $env:NUMBER_OF_PROCESSORS ) { $env:NUMBER_OF_PROCESSORS }
        else { [Environment]::ProcessorCount })

    # The 10-bit and 12-bit trees are independent static libraries - only the main shared tree
    # consumes them (PRE_LINK copy + /WHOLEARCHIVE), so nothing forces them to run one after the
    # other. Building them serially leaves the machine half idle for several minutes; building
    # both at once, each with half of the job budget, keeps the total concurrency unchanged.
    # The main tree runs afterwards with the full budget, because it is a single project tree.
    $SatelliteJobs = [Math]::Max(1, [int] ($TotalJobs / 2))

    $satellites = @(foreach ($tree in @('10bit', '12bit')) {
        Log-Information "Build x265 ${tree}-bit static (${Target}) with ${SatelliteJobs} jobs"

        $standardLog = "${PWD}/build_${tree}_${Target}.build.log"
        [pscustomobject]@{
            Tree = $tree
            Log = $standardLog
            Process = Start-Process -FilePath 'cmake' -NoNewWindow -PassThru `
                -ArgumentList (@('--build', "build_${tree}_${Target}", '--parallel', "$SatelliteJobs") + $CommonBuildOpts) `
                -RedirectStandardOutput $standardLog -RedirectStandardError "${standardLog}.err"
        }
    })

    # The wait itself is signalled by the OS on process exit; the limit is a guard against a hung
    # toolchain, not a poll interval.
    foreach ($satellite in $satellites) {
        if ( ! $satellite.Process.WaitForExit(3600000) ) {
            $satellite.Process.Kill()
            throw "x265 $($satellite.Tree)-bit build did not finish within 3600 s (see $($satellite.Log))"
        }
        if ( $satellite.Process.ExitCode -ne 0 ) {
            $lines = @(Get-Content $satellite.Log -Tail 40 -ErrorAction SilentlyContinue)
            Log-Warning "x265 $($satellite.Tree)-bit build output (last 40 lines of $($satellite.Log)):"
            Log-Warning ($lines -join [Environment]::NewLine)
            throw "x265 $($satellite.Tree)-bit build failed with exit code $($satellite.Process.ExitCode)"
        }
        Log-Debug "x265 $($satellite.Tree)-bit build finished, log: $($satellite.Log)"
    }

    # Build main shared last (links against the other two)
    Log-Information "Build x265 main shared (${Target})"
    Invoke-External cmake --build "build_${Target}" @CommonBuildOpts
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
}

function Fixup {
    Log-Information "Fixup (${Target})"
    Set-Location $Path

    if ( $ForceShared -and ( $script:Shared -eq $false ) ) {
        $Shared = $true
    } else {
        $Shared = $script:Shared.isPresent
    }

    if ( $Shared ) {
        # CMake installs the MSVC import library as lib/libx265.lib (OUTPUT_NAME=libx265 on MSVC).
        # Keep that canonical name so it matches the libx264.lib convention and is found by
        # obs-studio's FindLibx265.cmake (find_library NAMES x265 libx265), while also providing
        # an x265.lib alias for FFmpeg's pkg-config (-lx265) during its own build. The import
        # library is produced by the same per-arch CMake build as the DLL, so its machine type
        # always matches the DLL (no separate lib.exe /machine: regeneration needed).
        $LibDir = "$($script:ConfigData.OutputPath)/lib"
        $CanonicalImplib = "${LibDir}/libx265.lib"
        $FFmpegImplib = "${LibDir}/x265.lib"

        if ( Test-Path $CanonicalImplib ) {
            # The alias has to be refreshed whenever the canonical import library is newer than
            # it. x265 name-mangles its API entry point with X265_BUILD (x265_api_get_224 for
            # 4.4), and FFmpeg's pkg-config probe compiles against the freshly installed x265.h
            # but links -lx265. After a version bump the canonical lib is rebuilt while a stale
            # alias from the previous release survives in the shared output dir, so the probe
            # asks the old import library for the new symbol and configure dies with
            # "unresolved external symbol x265_api_get_<N>" / "x265 not found using pkg-config".
            $NeedsAlias = -not ( Test-Path $FFmpegImplib )
            if ( ! $NeedsAlias ) {
                $NeedsAlias = (Get-Item $FFmpegImplib).LastWriteTimeUtc -lt (Get-Item $CanonicalImplib).LastWriteTimeUtc
            }
            if ( $NeedsAlias ) {
                Copy-Item $CanonicalImplib $FFmpegImplib -Force
                Log-Debug "Created/refreshed FFmpeg alias ${FFmpegImplib} from ${CanonicalImplib}"
            }
        } elseif ( Test-Path $FFmpegImplib ) {
            Copy-Item $FFmpegImplib $CanonicalImplib
            Log-Debug "Created canonical import library ${CanonicalImplib} from ${FFmpegImplib}"
        } else {
            Log-Warning "x265 import library not found in ${LibDir}; expected libx265.lib"
        }
    }
}
