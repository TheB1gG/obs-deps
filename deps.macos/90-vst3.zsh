autoload -Uz log_debug log_error log_info log_status log_output

## Dependency Information
local name='vst3sdk'
local version='3.8.1_build_84'
local url='https://github.com/steinbergmedia/vst3sdk.git'
local hash="3cdf9ca5d1f5b1b21e0a86832aa4abe55607bd96"

## Build Steps
setup() {
  log_info "Setup (%F{3}${target}%f)"
  setup_dep ${url} ${hash}
}

install() {
  log_info "Install (%F{3}${target}%f)"
  cd ${dir}

  mkdir -p \
    ${target_config[output_dir]}/include \
    ${target_config[output_dir]}/licenses/vst3sdk

  mkdir -p ${target_config[output_dir]}/include/vst3sdk
  cp -R base ${target_config[output_dir]}/include/vst3sdk/
  cp -R pluginterfaces "${target_config[output_dir]}/include/vst3sdk/"

  mkdir -p ${target_config[output_dir]}/include/vst3sdk/public.sdk
  cp -R public.sdk/source ${target_config[output_dir]}/include/vst3sdk/public.sdk/

  if [[ -f "LICENSE.txt" ]]; then
    cp LICENSE.txt ${target_config[output_dir]}/licenses/vst3sdk/
  fi
}
