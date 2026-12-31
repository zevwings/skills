#!/usr/bin/env sh
set -eu

SKILLS_REPO="${SKILLS_REPO:-zevwings/skills}"
SKILLS_REF="${SKILLS_REF:-main}"
SKILLS_DEST="${SKILLS_DEST:-$HOME/.agents/skills}"

MODE="install"
REQUESTED_SKILLS=""
UNINSTALL_SKILLS=""
LINK_CLAUDE=0
LINK_GEMINI=0
USE_LOCAL=0
LOCAL_DIR=""
TMP_DIR=""

usage() {
  cat <<'EOF'
Install, update, list, or uninstall reusable Agent Skills.

Usage:
  install.sh [options]
  curl -fsSL https://raw.githubusercontent.com/zevwings/skills/main/install.sh | sh
  curl -fsSL https://raw.githubusercontent.com/zevwings/skills/main/install.sh | sh -s -- [options]

Options:
  --repo <owner/repo>   GitHub repository (default: zevwings/skills)
  --ref <ref>           Branch, tag, or commit SHA (default: main)
  --dest <dir>          Destination skills directory (default: $HOME/.agents/skills)
  --skill <name>        Install only the named skill (repeatable)
  --list                List available skills without modifying destination
  --uninstall <name>    Remove an installed skill and matching symlinks (repeatable)
  --link-claude         Symlink installed skills into $HOME/.claude/skills
  --link-gemini         Symlink installed skills into $HOME/.gemini/config/skills
  --local [dir]         Use a local checkout instead of downloading from GitHub
  -h, --help            Show this help message

Environment variables:
  SKILLS_REPO           Default value for --repo
  SKILLS_REF            Default value for --ref
  SKILLS_DEST           Default value for --dest
  GITHUB_TOKEN          Optional bearer token for private repositories
EOF
}

die() {
  printf 'error: %s\n' "$1" >&2
  exit 1
}

cleanup() {
  if [ -n "$TMP_DIR" ] && [ -d "$TMP_DIR" ]; then
    rm -rf "$TMP_DIR"
  fi
}

trap cleanup EXIT INT TERM

validate_skill_name() {
  name="$1"
  case "$name" in
    ""|.|..|*/*)
      die "invalid skill name: $name"
      ;;
  esac
  if ! printf '%s\n' "$name" | grep -Eq '^[A-Za-z0-9._-]+$'; then
    die "invalid skill name: $name"
  fi
}

append_line() {
  current="$1"
  item="$2"
  if [ -z "$current" ]; then
    printf '%s' "$item"
  else
    printf '%s\n%s' "$current" "$item"
  fi
}

resolve_dest_abs() {
  mkdir -p "$SKILLS_DEST"
  (CDPATH= cd -- "$SKILLS_DEST" && pwd)
}

resolve_local_root() {
  if [ -n "$LOCAL_DIR" ]; then
    [ -d "$LOCAL_DIR" ] || die "local directory not found: $LOCAL_DIR"
    (CDPATH= cd -- "$LOCAL_DIR" && pwd)
    return
  fi

  if [ -f "$0" ]; then
    script_dir="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
    printf '%s\n' "$script_dir"
    return
  fi

  die "--local requires a directory path when executed from stdin"
}

fetch_source_root() {
  if [ "$USE_LOCAL" -eq 1 ]; then
    src_root="$(resolve_local_root)"
    [ -d "${src_root}/skills" ] || die "skills/ directory not found in ${src_root}"
    printf '%s\n' "$src_root"
    return
  fi

  command -v curl >/dev/null 2>&1 || die "curl is required"
  command -v tar >/dev/null 2>&1 || die "tar is required"

  case "$SKILLS_REPO" in
    */*) ;;
    *) die "invalid repository format (expected owner/repo): $SKILLS_REPO" ;;
  esac
  [ -n "$SKILLS_REF" ] || die "--ref cannot be empty"

  TMP_DIR="$(mktemp -d)"
  archive_path="${TMP_DIR}/skills.tar.gz"
  extract_dir="${TMP_DIR}/extract"
  mkdir -p "$extract_dir"

  archive_url="https://github.com/${SKILLS_REPO}/archive/${SKILLS_REF}.tar.gz"
  if [ -n "${GITHUB_TOKEN:-}" ]; then
    curl -fsSL -H "Authorization: Bearer ${GITHUB_TOKEN}" "$archive_url" -o "$archive_path"
  else
    curl -fsSL "$archive_url" -o "$archive_path"
  fi

  tar -xzf "$archive_path" -C "$extract_dir"

  found=""
  for candidate in "$extract_dir"/*; do
    if [ -d "${candidate}/skills" ]; then
      found="$candidate"
      break
    fi
  done

  [ -n "$found" ] || die "no top-level skills/ directory found in archive from ${SKILLS_REPO}@${SKILLS_REF}"
  printf '%s\n' "$found"
}

list_available_skills() {
  src_skills_dir="$1"
  for entry in "$src_skills_dir"/*; do
    if [ -d "$entry" ] && [ -f "${entry}/SKILL.md" ]; then
      basename "$entry"
    fi
  done | sort
}

install_skill() {
  src_skills_dir="$1"
  dest_abs="$2"
  name="$3"

  validate_skill_name "$name"
  src_dir="${src_skills_dir}/${name}"
  [ -d "$src_dir" ] || die "skill not found: $name"
  [ -f "${src_dir}/SKILL.md" ] || die "missing SKILL.md in skill: $name"

  target_dir="${dest_abs}/${name}"
  stage_dir="${dest_abs}/.${name}.stage.$$"
  bak_dir="${dest_abs}/.${name}.bak.$$"

  rm -rf "$stage_dir" "$bak_dir"
  cp -R "$src_dir" "$stage_dir"

  if [ -e "$target_dir" ] || [ -L "$target_dir" ]; then
    mv "$target_dir" "$bak_dir"
    if ! mv "$stage_dir" "$target_dir"; then
      mv "$bak_dir" "$target_dir" || true
      rm -rf "$stage_dir"
      die "failed to install skill: $name"
    fi
    rm -rf "$bak_dir"
  else
    if ! mv "$stage_dir" "$target_dir"; then
      rm -rf "$stage_dir"
      die "failed to install skill: $name"
    fi
  fi

  printf 'installed: %s -> %s\n' "$name" "$target_dir"
}

ensure_symlink() {
  link_root="$1"
  rel_prefix="$2"
  dest_abs="$3"
  name="$4"

  mkdir -p "$link_root"
  link_path="${link_root}/${name}"
  if [ -e "$link_path" ] && [ ! -L "$link_path" ]; then
    die "refusing to overwrite existing non-symlink path: $link_path"
  fi

  default_dest="${HOME}/.agents/skills"
  if [ -d "$default_dest" ]; then
    default_dest_abs="$(CDPATH= cd -- "$default_dest" && pwd)"
  else
    default_dest_abs="$default_dest"
  fi

  if [ "$dest_abs" = "$default_dest_abs" ]; then
    link_target="${rel_prefix}/${name}"
  else
    link_target="${dest_abs}/${name}"
  fi

  if [ -L "$link_path" ]; then
    rm -f "$link_path"
  fi
  ln -s "$link_target" "$link_path"
  printf 'linked: %s -> %s\n' "$link_path" "$link_target"
}

remove_matching_symlink() {
  link_root="$1"
  rel_prefix="$2"
  dest_abs="$3"
  name="$4"

  link_path="${link_root}/${name}"
  [ -L "$link_path" ] || return 0

  current_target="$(readlink "$link_path")"
  if [ "$current_target" = "${dest_abs}/${name}" ] || [ "$current_target" = "${rel_prefix}/${name}" ]; then
    rm -f "$link_path"
    printf 'unlinked: %s\n' "$link_path"
  fi
}

uninstall_skill() {
  dest_abs="$1"
  name="$2"

  validate_skill_name "$name"
  target_dir="${dest_abs}/${name}"

  if [ -e "$target_dir" ] || [ -L "$target_dir" ]; then
    rm -rf "$target_dir"
    printf 'removed: %s\n' "$target_dir"
  else
    printf 'not installed: %s\n' "$target_dir"
  fi

  remove_matching_symlink "${HOME}/.claude/skills" "../../.agents/skills" "$dest_abs" "$name"
  remove_matching_symlink "${HOME}/.gemini/config/skills" "../../../.agents/skills" "$dest_abs" "$name"
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --repo)
      [ "$#" -ge 2 ] || die "--repo requires a value"
      SKILLS_REPO="$2"
      shift 2
      ;;
    --ref)
      [ "$#" -ge 2 ] || die "--ref requires a value"
      SKILLS_REF="$2"
      shift 2
      ;;
    --dest)
      [ "$#" -ge 2 ] || die "--dest requires a value"
      SKILLS_DEST="$2"
      shift 2
      ;;
    --skill)
      [ "$#" -ge 2 ] || die "--skill requires a skill name"
      validate_skill_name "$2"
      REQUESTED_SKILLS="$(append_line "$REQUESTED_SKILLS" "$2")"
      shift 2
      ;;
    --list)
      MODE="list"
      shift
      ;;
    --uninstall)
      [ "$#" -ge 2 ] || die "--uninstall requires a skill name"
      validate_skill_name "$2"
      MODE="uninstall"
      UNINSTALL_SKILLS="$(append_line "$UNINSTALL_SKILLS" "$2")"
      shift 2
      ;;
    --link-claude)
      LINK_CLAUDE=1
      shift
      ;;
    --link-gemini)
      LINK_GEMINI=1
      shift
      ;;
    --local)
      USE_LOCAL=1
      if [ "$#" -ge 2 ]; then
        case "$2" in
          -*)
            shift
            ;;
          *)
            LOCAL_DIR="$2"
            shift 2
            ;;
        esac
      else
        shift
      fi
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      die "unknown option: $1 (use --help for usage)"
      ;;
  esac
done

case "$MODE" in
  uninstall)
    [ -n "$UNINSTALL_SKILLS" ] || die "no skill specified for --uninstall"
    dest_abs="$(resolve_dest_abs)"
    old_ifs="$IFS"
    IFS='
'
    for name in $UNINSTALL_SKILLS; do
      IFS="$old_ifs"
      [ -n "$name" ] && uninstall_skill "$dest_abs" "$name"
      IFS='
'
    done
    IFS="$old_ifs"
    ;;
  list)
    src_root="$(fetch_source_root)"
    list_available_skills "${src_root}/skills"
    ;;
  install)
    src_root="$(fetch_source_root)"
    src_skills_dir="${src_root}/skills"
    dest_abs="$(resolve_dest_abs)"

    if [ -n "$REQUESTED_SKILLS" ]; then
      selected="$REQUESTED_SKILLS"
    else
      selected="$(list_available_skills "$src_skills_dir")"
    fi

    [ -n "$selected" ] || die "no skills found to install"

    old_ifs="$IFS"
    IFS='
'
    for name in $selected; do
      IFS="$old_ifs"
      if [ -n "$name" ]; then
        install_skill "$src_skills_dir" "$dest_abs" "$name"
        if [ "$LINK_CLAUDE" -eq 1 ]; then
          ensure_symlink "${HOME}/.claude/skills" "../../.agents/skills" "$dest_abs" "$name"
        fi
        if [ "$LINK_GEMINI" -eq 1 ]; then
          ensure_symlink "${HOME}/.gemini/config/skills" "../../../.agents/skills" "$dest_abs" "$name"
        fi
      fi
      IFS='
'
    done
    IFS="$old_ifs"
    ;;
esac
