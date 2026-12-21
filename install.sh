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

installer_args=("$@")
enable_menu=true
case ${1-} in
  --enable-menu) shift ;;
  --no-menu) enable_menu=false; shift ;;
  -h|--help) usage; exit 0 ;;
esac
if (( $# )); then
  usage >&2
  exit 2
fi

if [[ -z ${BASH_SOURCE[0]-} ]]; then
  command -v git >/dev/null || die 'git is required for installation from GitHub.'
  checkout="${XDG_DATA_HOME:-"$HOME/.local/share"}/herdr-pane-labels"
  origin=https://github.com/houseandann/herdr-pane-labels.git
  if [[ -e $checkout || -L $checkout ]]; then
    [[ -d $checkout/.git && ! -L $checkout && $(git -C "$checkout" config --local --get remote.origin.url) == "$origin" ]] \
      || die "$checkout already exists outside this installer."
  else
    mkdir -p -- "$(dirname -- "$checkout")"
    git clone --depth 1 --branch main -- "$origin" "$checkout"
  fi
  exec bash "$checkout/install.sh" "${installer_args[@]}"
fi

repo=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
command -v herdr-app >/dev/null || die 'herdr-app is required.'
if "$enable_menu"; then
  command -v jq >/dev/null || die 'jq is required to enable the terminal menu.'
  status_json=$(herdr-app status) || die 'Open Herdr App to enable the terminal menu, or run with --no-menu to install only.'
  layout=$(jq -er '.layout | select(type == "string" and length > 0)' <<< "$status_json") \
    || die 'Could not determine the active layout.'
fi

sources=("$repo/mods/pane-labels" "$repo/mods/pane-labels-menu" "$repo/bin/herdr-labels")
destinations=("$app_home/mods/pane-labels" "$app_home/mods/pane-labels-menu" "$bin_dir/herdr-labels")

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
  if [[ -d $source && -d $destination ]] &&
    diff -qr --exclude=gpui-kit.d.ts --exclude=jsconfig.json -- "$source/" "$destination/" >/dev/null; then
    continue
  fi
  die "$destination already exists with different contents. Keep a backup before moving it and retrying."
done

herdr-app check "$repo/mods/pane-labels"
herdr-app check "$repo/mods/pane-labels-menu"

mkdir -p -- "$app_home/mods" "$bin_dir"
for i in "${!sources[@]}"; do
  destination=${destinations[i]}
  if [[ -e $destination || -L $destination ]]; then
    printf 'Using %s\n' "$destination"
  else
    ln -sT -- "${sources[i]}" "$destination"
    printf 'Installed %s\n' "$destination"
  fi
done

for command_name in herdr-pane herdr-panes; do
  legacy="$bin_dir/$command_name"
  [[ -L $legacy ]] || continue
  case $(readlink -m -- "$legacy") in
    "$repo/bin/herdr-pane"|"$repo/bin/herdr-labels")
      unlink -- "$legacy"
      ;;
  esac
done

if ! "$enable_menu"; then
  exit 0
fi

layout_file="$app_home/layouts/$layout.json"
if jq -e '.terminal_menu == "pane-labels-menu"' "$layout_file" >/dev/null; then
  printf 'Edit labels is already enabled on layout %s.\n' "$layout"
  exit 0
fi

clone="$layout-pane-labels"
clone_file="$app_home/layouts/$clone.json"
if [[ -e $clone_file || -L $clone_file ]]; then
  jq -e --arg base "$layout" '
    .cloned_from.name == $base and .terminal_menu == "pane-labels-menu"
  ' "$clone_file" >/dev/null || die "$clone_file already exists with different settings."
  herdr-app do layout.switch "$(jq -nc --arg name "$clone" '{name: $name}')" >/dev/null
else
  herdr-app do layout.clone "$(jq -nc --arg name "$layout" --arg as "$clone" '{name: $name, as: $as}')" >/dev/null
  temporary=$(mktemp "$clone_file.XXXXXX")
  trap 'rm -f -- "$temporary"' EXIT
  jq '.terminal_menu = "pane-labels-menu"' "$clone_file" > "$temporary"
  mv -T -- "$temporary" "$clone_file"
  trap - EXIT
fi

printf 'Enabled Edit labels on layout %s.\n' "$clone"
