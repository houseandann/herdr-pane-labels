#!/usr/bin/env bash
set -euo pipefail

app_home=${HERDR_APP_HOME:-"$HOME/.config/herdr-app"}
bin_dir=${HERDR_PANE_LABELS_BIN_DIR:-"$HOME/.local/bin"}
export HERDR_APP_HOME="$app_home"

usage() {
  printf '%s\n' 'Usage: install.sh [--enable-menu | --no-menu]'
  printf '%s\n' 'The terminal context menu is enabled by default.'
}

die() {
  printf 'install.sh: %s\n' "$*" >&2
  exit 1
}

confirm_cli_overwrite() {
  local answer
  {
    printf 'Overwrite existing %s? [y/N] ' "$1" >&3
    IFS= read -r answer <&3
  } 2>/dev/null 3<>/dev/tty || return 1
  case $answer in
    [yY]|[yY][eE][sS]) return 0 ;;
    *) return 1 ;;
  esac
}

replace_cli_link() (
  local staging
  staging=$(mktemp -d "$bin_dir/.herdr-labels.XXXXXX")
  trap 'rm -f "$staging/herdr-labels"; rmdir "$staging"' EXIT
  ln -s "$1" "$staging/herdr-labels"
  [[ ! -d $2 ]] || die "$2 points to a directory."
  mv -f "$staging/herdr-labels" "$2"
)

same_mod_files() (
  local file name
  shopt -s dotglob
  for file in "$1"/* "$2"/*; do
    [[ -e $file || -L $file ]] || continue
    name=${file##*/}
    case $name in gpui-kit.d.ts|jsconfig.json) continue ;; esac
    if [[ -d $1/$name && -d $2/$name ]]; then
      diff -r "$1/$name" "$2/$name" >/dev/null || return 1
    else
      [[ -f $1/$name && -f $2/$name ]] && cmp -s "$1/$name" "$2/$name" || return 1
    fi
  done
)

finish_download() {
  local staging=$1 package_dir=$2 installed=$3
  if [[ -d $staging/previous ]] && ! "$installed"; then
    if [[ -e $package_dir || -L $package_dir ]]; then
      mv "$package_dir" "$staging/failed-package" ||
        die "Could not restore the previous package. It is still at $staging/previous."
    fi
    mv "$staging/previous" "$package_dir" ||
      die "Could not restore the previous package. It is still at $staging/previous."
    printf '%s\n' 'Restored the previous package after installation failed.' >&2
  fi
  rm -rf "$staging"
}

download_package() (
  local data_dir package_dir staging origin installed=false
  data_dir=${XDG_DATA_HOME:-"$HOME/.local/share"}
  package_dir="$data_dir/herdr-pane-labels"
  origin=https://github.com/houseandann/herdr-pane-labels

  mkdir -p "$data_dir"
  staging="$data_dir/.herdr-pane-labels-install"
  mkdir -m 700 "$staging" || die "Another installation is using $staging."
  trap 'finish_download "$staging" "$package_dir" "$installed"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  if [[ -e $package_dir || -L $package_dir ]]; then
    [[ -d $package_dir && ! -L $package_dir ]] || die "$package_dir must be a directory and not a symlink."
    printf '%s\n' 'Updating Herdr Pane Labels...'
  else
    printf '%s\n' 'Downloading Herdr Pane Labels...'
  fi

  mkdir "$staging/package"
  curl -fsSL "$origin/archive/refs/heads/main.tar.gz" -o "$staging/package.tar.gz"
  tar -xzf "$staging/package.tar.gz" --strip-components 1 -C "$staging/package"
  if [[ ! -f $staging/package/install.sh || ! -x $staging/package/bin/herdr-labels ||
    ! -f $staging/package/mods/pane-labels/mod.json || ! -f $staging/package/mods/pane-labels-menu/mod.json ]]; then
    die 'The downloaded package is incomplete.'
  fi

  if [[ -d $package_dir ]] &&
    cmp -s "$package_dir/install.sh" "$staging/package/install.sh" &&
    cmp -s "$package_dir/bin/herdr-labels" "$staging/package/bin/herdr-labels" &&
    same_mod_files "$package_dir/mods/pane-labels" "$staging/package/mods/pane-labels" &&
    same_mod_files "$package_dir/mods/pane-labels-menu" "$staging/package/mods/pane-labels-menu"; then
    bash "$package_dir/install.sh" "$@"
    exit
  fi

  if [[ -d $package_dir ]]; then
    mv "$package_dir" "$staging/previous"
  fi
  mv "$staging/package" "$package_dir" || die 'Could not place the downloaded package in the installation directory.'
  bash "$package_dir/install.sh" "$@"
  installed=true
)

option=--enable-menu
enable_menu=true
case ${1-} in
  --enable-menu) shift ;;
  --no-menu) option=--no-menu; enable_menu=false; shift ;;
  -h|--help) usage; exit 0 ;;
esac
if (( $# )); then
  usage >&2
  exit 2
fi

if [[ -z ${BASH_SOURCE[0]-} ]]; then
  download_package "$option"
  exit
fi

repo=$(CDPATH= cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
command -v herdr-app >/dev/null || die 'herdr-app is required.'
if "$enable_menu"; then
  command -v jq >/dev/null || die 'jq is required to enable the terminal menu.'
  status_json=$(herdr-app status) || die 'Open Herdr App to enable the terminal menu, or run with --no-menu to install only.'
  layout=$(jq -er '.layout | select(type == "string" and length > 0)' <<< "$status_json") \
    || die 'Could not determine the active layout.'
fi

sources=("$repo/mods/pane-labels" "$repo/mods/pane-labels-menu")
destinations=("$app_home/mods/pane-labels" "$app_home/mods/pane-labels-menu")
cli_source="$repo/bin/herdr-labels"
cli_destination="$bin_dir/herdr-labels"
[[ -f $cli_source && -x $cli_source ]] || die "Missing executable $cli_source"
[[ ! -d $cli_destination ]] || die "$cli_destination points to a directory."

for i in "${!sources[@]}"; do
  source=${sources[i]}
  destination=${destinations[i]}
  [[ -e $source ]] || die "Missing release file $source"
  if [[ ! -e $destination && ! -L $destination ]]; then
    continue
  fi
  if [[ -L $destination && $source -ef $destination ]]; then
    continue
  fi
  if [[ -d $source && -d $destination ]] && same_mod_files "$source" "$destination"; then
    continue
  fi
  die "$destination already exists with different contents. Keep a backup before moving it and retrying."
done

herdr-app check "$repo/mods/pane-labels"
herdr-app check "$repo/mods/pane-labels-menu"

mkdir -p "$app_home/mods" "$bin_dir"
for i in "${!sources[@]}"; do
  destination=${destinations[i]}
  if [[ -e $destination || -L $destination ]]; then
    printf 'Using %s\n' "$destination"
  else
    ln -sn "${sources[i]}" "$destination"
    printf 'Installed %s\n' "$destination"
  fi
done

if [[ -L $cli_destination && $cli_source -ef $cli_destination ]]; then
  printf 'Using %s\n' "$cli_destination"
elif [[ -e $cli_destination || -L $cli_destination ]]; then
  if confirm_cli_overwrite "$cli_destination"; then
    replace_cli_link "$cli_source" "$cli_destination"
    printf 'Replaced %s\n' "$cli_destination"
  else
    printf 'Keeping existing %s\n' "$cli_destination"
  fi
else
  ln -sn "$cli_source" "$cli_destination"
  printf 'Installed %s\n' "$cli_destination"
fi

for command_name in herdr-pane herdr-panes; do
  legacy="$bin_dir/$command_name"
  [[ -L $legacy ]] || continue
  if [[ $legacy -ef $cli_source || $(readlink "$legacy") == "$repo/bin/herdr-pane" ]]; then
    unlink "$legacy"
  fi
done

if ! "$enable_menu"; then
  exit 0
fi

layout_file="$app_home/layouts/$layout.json"
if jq -e '.terminal_menu == "pane-labels-menu"' "$layout_file" >/dev/null; then
  printf 'Edit labels is already enabled on layout %s.\n' "$layout"
  exit 0
fi

clone_base="$layout-pane-labels"
clone="$clone_base"
clone_file="$app_home/layouts/$clone.json"
suffix=2
while [[ -e $clone_file || -L $clone_file ]]; do
  jq -e --arg base "$layout" '
    .cloned_from.name == $base and .terminal_menu == "pane-labels-menu"
  ' "$clone_file" >/dev/null || die "$clone_file already exists with different settings."
  if jq -r '.. | objects | .content? | objects | .mod | strings' "$clone_file" |
    while IFS= read -r mod; do
      [[ -f "$app_home/mods/$mod/mod.json" ]] || exit 1
    done; then
    herdr-app do layout.switch "$(jq -nc --arg name "$clone" '{name: $name}')" >/dev/null
    printf 'Enabled Edit labels on layout %s.\n' "$clone"
    exit 0
  fi
  clone="$clone_base-$suffix"
  clone_file="$app_home/layouts/$clone.json"
  suffix=$((suffix + 1))
done

herdr-app do layout.clone "$(jq -nc --arg name "$layout" --arg as "$clone" '{name: $name, as: $as}')" >/dev/null
temporary=$(mktemp "$clone_file.XXXXXX")
trap 'rm -f "$temporary"' EXIT
jq '.terminal_menu = "pane-labels-menu"' "$clone_file" > "$temporary"
mv -f "$temporary" "$clone_file"
trap - EXIT

printf 'Enabled Edit labels on layout %s.\n' "$clone"
