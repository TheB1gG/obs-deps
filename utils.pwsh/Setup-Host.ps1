function Setup-Host {
    if ( ! ( Test-Path function:Log-Output ) ) {
        . $PSScriptRoot/Logger.ps1
    }

    if ( ! ( Test-Path function:Check-Git ) ) {
        . $PSScriptRoot/Check-Git.ps1
    }

    Check-Git

    if ( ! ( Test-Path function:Invoke-External ) ) {
        . $PSScriptRoot/Invoke-External.ps1
    }

    try {
        $script:ProjectRoot = Invoke-External git rev-parse --show-toplevel 2>$null
    } catch {
        Log-Warning "Not running in a git repository, interpreting project root instead"
        $script:ProjectRoot = $($script:PSScriptRoot)
    }

    # The build root is per-target on purpose: every dependency unpacks its sources below this
    # directory (and CMake/MSBuild caches record the target's compiler), so a shared root makes
    # x86 and x64 builds mutually exclusive - they would overwrite each other's source trees.
    # With a target suffix the two can run at the same time (a CI matrix on a large runner, a
    # local "build both architectures" run), and "-Clean" of one architecture cannot destroy
    # the other architecture's state.
    # ".gitignore" uses "/*_build_temp", which keeps matching the suffixed directories.
    $script:WorkRoot = "${ProjectRoot}/windows_build_temp_${script:Target}"

    # Downloaded archives are shared between the per-target build roots: x86, x64 and arm64 need
    # the same archives, and the roots are created/cleaned independently. ".gitignore" matches
    # "/*_build_temp", so this directory is ignored as well.
    $script:DownloadRoot = "${ProjectRoot}/windows_build_temp/downloads"

    # CMake dependencies are built through MSBuild, and "cmake --build" defaults to a *single*
    # MSBuild node, which leaves most of the machine idle on every multi-project dependency.
    # CMAKE_BUILD_PARALLEL_LEVEL (CMake >= 3.12) is turned into "msbuild /m:N", so set it to the
    # number of logical CPUs - unless the caller already chose a value (CI jobs and local
    # experiments can override). Measured on 24 logical CPUs: ffmpegdeps x64 38:38 -> 31:21.
    # NUMBER_OF_PROCESSORS is used instead of [Environment]::ProcessorCount on purpose: the latter
    # reports the CPUs inside the *current affinity mask*, which is reduced on constrained shells.
    if ( ! $env:CMAKE_BUILD_PARALLEL_LEVEL ) {
        $env:CMAKE_BUILD_PARALLEL_LEVEL = $(if ( $env:NUMBER_OF_PROCESSORS ) { $env:NUMBER_OF_PROCESSORS } else { [Environment]::ProcessorCount })
        Log-Debug "Set CMAKE_BUILD_PARALLEL_LEVEL to '$($env:CMAKE_BUILD_PARALLEL_LEVEL)'"
    } else {
        Log-Debug "CMAKE_BUILD_PARALLEL_LEVEL already set to '$($env:CMAKE_BUILD_PARALLEL_LEVEL)'"
    }

    if ( ! ( $script:SkipAll -or $script:SkipDeps ) ) {
        if ( ! ( Test-Path function:Install-BuildDependencies ) ) {
            . $PSScriptRoot/Install-BuildDependencies.ps1
        }

        Install-BuildDependencies -WingetFile ${script:PSScriptRoot}/.Wingetfile
    } else {
        Log-Debug "Skipping Install-BuildDependencies"
    }
}

function Cleanup {
    Log-Debug "Running Cleanup actions"
}

$script:HostArchitecture = ([System.Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture).ToString().ToLower()
