#!/usr/bin/env bash

# NovaBackuper - Interactive x-ui backup installer
# Author: @power0matin
# Version: v2.0.0

set -Eeuo pipefail

#######################################
#            Global constants         #
#######################################

readonly PROJECT_NAME="NovaBackuper"
readonly VERSION="v2.0.0"
readonly OWNER="@power0matin"

readonly SCRIPT_SUFFIX="_backuper_script.sh"
readonly TAG="_backuper."
readonly BACKUP_SUFFIX="${TAG}zip"
readonly SPLIT_SIZE="49m"   # per-part size for zip split

#######################################
#           ANSI color codes          #
#######################################

declare -A C=(
  [r]='\033[1;31m'   [g]='\033[1;92m'
  [b]='\033[1;34m'   [c]='\033[1;36m'
  [m]='\033[1;35m'   [y]='\033[1;33m'
  [o]='\033[1;38;5;208m' [w]='\033[1;37m'
  [d]='\033[2;37m'   [u]='\033[4m'
  [reset]='\033[0m'  [bold]='\033[1m'
  [dim]='\033[2m'    [inv]='\033[7m'
  [green]='\033[1;92m'
)

# Box-drawing characters
readonly BOX_TL="┌" BOX_TR="┐" BOX_BL="└" BOX_BR="┘"
readonly BOX_H="─" BOX_V="│"
readonly BOX_T="├" BOX_B="┤"

#######################################
#       Logging & helper functions    #
#######################################

# NovaBackuper UI layout v2
readonly UI_WIDTH=50

# Repeat a character without hard-coding border lengths.
repeat_char() {
  local count="$1" char="$2" out=""
  (( count > 0 )) || { printf ''; return; }
  printf -v out '%*s' "$count" ''
  out=${out// /$char}
  printf '%s' "$out"
}

# Strip ANSI SGR sequences for visible-width calculations.
visible_text() {
  printf '%b' "$1" | sed -E $'s/\\x1B\\[[0-9;]*m//g'
}

ui_row() {
  local text="$1" clean len pad_count pad
  clean=$(visible_text "$text")
  # Bash may count UTF-8 box-drawing characters as multiple bytes under C locale.
  # The TUI uses single-column box glyphs, so normalize them for width math.
  local width_clean=${clean//│/x}
  len=${#width_clean}

  if (( len > UI_WIDTH )); then
    # Keep the frame intact if a future label is too long.
    text="${clean:0:UI_WIDTH}"
    len=$UI_WIDTH
  fi

  pad_count=$((UI_WIDTH - len))
  printf -v pad '%*s' "$pad_count" ''
  printf '%b' "${C[d]}${BOX_V}${C[reset]}"
  printf '%b' "$text"
  printf '%s' "$pad"
  printf '%b\n' "${C[d]}${BOX_V}${C[reset]}"
}

ui_title() {
  local text="$*" clean len left right
  clean=$(visible_text "$text")
  # Bash may count UTF-8 box-drawing characters as multiple bytes under C locale.
  # The TUI uses single-column box glyphs, so normalize them for width math.
  local width_clean=${clean//│/x}
  len=${#width_clean}

  if (( len > UI_WIDTH )); then
    text="${clean:0:UI_WIDTH}"
    clean="$text"
    len=$UI_WIDTH
  fi

  left=$(( (UI_WIDTH - len) / 2 ))
  right=$(( UI_WIDTH - len - left ))

  printf -v lpad '%*s' "$left" ''
  printf -v rpad '%*s' "$right" ''
  printf '%b' "${C[d]}${BOX_V}${C[reset]}"
  printf '%s' "$lpad"
  printf '%b' "${C[c]}${C[b]}${text}${C[reset]}"
  printf '%s' "$rpad"
  printf '%b\n' "${C[d]}${BOX_V}${C[reset]}"
}

ui_separator() {
  printf '%b%s%s%b\n' \
    "${C[d]}${BOX_T}" "$(repeat_char "$UI_WIDTH" "$BOX_H")" \
    "${BOX_B}" "${C[reset]}"
}

# Print a horizontal rule matching the UI width.
hr() {
  printf '%b%s%b\n' "${C[d]}" "$(repeat_char "$UI_WIDTH" "$BOX_H")" "${C[reset]}"
}

# Section title kept for compatibility with older callers.
title() {
  ui_title "$*"
}

# Compact box around text.
box() {
  local text="$*" len=${#text} border=""
  border=$(repeat_char $((len + 2)) "$BOX_H")
  printf '%b%s%b\n' "${C[d]}${BOX_TL}" "$border" "${BOX_TR}${C[reset]}"
  printf '%b %b%s%b %b\n' \
    "${C[d]}${BOX_V}${C[reset]}" "${C[w]}" "$text" \
    "${C[reset]}" "${C[d]}${BOX_V}${C[reset]}"
  printf '%b%s%b\n' "${C[d]}${BOX_BL}" "$border" "${BOX_BR}${C[reset]}"
}

# Single, consistently padded menu item.
item() {
  local num="$1" desc="$2"
  ui_row "  ${C[c]}${num}${C[reset]} ${C[d]}${BOX_V}${C[reset]} ${C[w]}${desc}${C[reset]}"
}

# Fixed-width menu frame. All callers inherit the same width.
menu_header() {
  printf '%b%s%s%b\n' \
    "${C[d]}${BOX_TL}" "$(repeat_char "$UI_WIDTH" "$BOX_H")" \
    "${BOX_TR}" "${C[reset]}"
}
menu_footer() {
  printf '%b%s%s%b\n' \
    "${C[d]}${BOX_BL}" "$(repeat_char "$UI_WIDTH" "$BOX_H")" \
    "${BOX_BR}" "${C[reset]}"
}

log()     { echo -e "  ${C[c]}${BOX_V}${C[reset]} ${C[c]}i${C[reset]}  $*"; }
warn()    { echo -e "  ${C[c]}${BOX_V}${C[reset]} ${C[y]}!${C[reset]}  $*" >&2; }
error()   { echo -e "  ${C[c]}${BOX_V}${C[reset]} ${C[r]}✗${C[reset]}  $*" >&2; exit 1; }
wrong()   { echo -e "  ${C[c]}${BOX_V}${C[reset]} ${C[r]}✗${C[reset]}  $*" >&2; }
success() { echo -e "  ${C[c]}${BOX_V}${C[reset]} ${C[g]}✓${C[reset]}  $*"; }
print()   { echo -e "  ${C[d]}${BOX_V}${C[reset]} $*"; }
input()       { read -p "$(echo -e "  ${C[o]}▸${C[reset]} ${C[o]}$1${C[reset]} ")" "$2"; }
input_secret(){ read -s -p "$(echo -e "  ${C[o]}▸${C[reset]} ${C[o]}$1${C[reset]} ")" "$2"; echo; }
confirm()     { read -p "$(echo -e "  ${C[m]}▸${C[reset]} ${C[m]}Press [Enter] to continue...${C[reset]}")"; }

#######################################
#           System utilities          #
#######################################

check_root() {
  [[ $EUID -eq 0 ]] || error "This script must be run as root"
}

detect_package_manager() {
  if command -v apt-get &>/dev/null; then
    echo "apt"
  elif command -v dnf &>/dev/null; then
    echo "dnf"
  elif command -v yum &>/dev/null; then
    echo "yum"
  elif command -v pacman &>/dev/null; then
    echo "pacman"
  else
    error "Unsupported package manager"
  fi
}

update_os() {
  local package_manager
  package_manager=$(detect_package_manager)
  log "Updating the system using $package_manager..."

  case $package_manager in
    apt)
      apt-get update -y && apt-get upgrade -y || error "Failed to update the system"
      ;;
    dnf|yum)
      $package_manager update -y || error "Failed to update the system"
      ;;
    pacman)
      pacman -Syu --noconfirm || error "Failed to update the system"
      ;;
  esac
  success "System updated successfully"
}

install_dependencies() {
  local package_manager
  package_manager=$(detect_package_manager)

  local cron_pkg=""
  case "$package_manager" in
    apt) cron_pkg="cron" ;;
    dnf|yum) cron_pkg="cronie" ;;
    pacman) cron_pkg="cronie" ;;
  esac

  # Minimal, actually-used dependencies
  local python_pkg="python3"
  [[ "$package_manager" == "pacman" ]] && python_pkg="python"
  local packages=("zip" "curl" "$cron_pkg" "$python_pkg" "ca-certificates" "tzdata")

  log "Installing dependencies: ${packages[*]}..."

  case "$package_manager" in
    apt)
      apt-get update -y || error "Failed to update apt cache"
      apt-get install -y "${packages[@]}" || error "Failed to install dependencies"
      ;;
    dnf|yum)
      $package_manager install -y "${packages[@]}" || error "Failed to install dependencies"
      ;;
    pacman)
      pacman -Sy --noconfirm "${packages[@]}" || error "Failed to install dependencies"
      ;;
  esac

  success "Dependencies installed successfully"
}

#######################################
#        Encryption utilities         #
#######################################

# Detect available encryption tool: sets ENCRYPT_TOOL to "7z", "zip", or ""
detect_encrypt_tool() {
  if command -v 7z &>/dev/null; then
    echo "7z"
  elif command -v zip &>/dev/null; then
    echo "zip"
  else
    echo ""
  fi
}

# Validate that an encryption tool is available when encryption is requested
require_encrypt_tool() {
  local tool
  tool=$(detect_encrypt_tool)
  if [[ -z "$tool" ]]; then
    error "Encryption requested but neither 7z nor zip is available. Please install p7zip-full or zip."
  fi
  echo "$tool"
}

#######################################
#       Telegram SOCKS5 proxy         #
#######################################

# Only socks5:// proxies are accepted:  socks5://USER:PASS@HOST:PORT
#
# USER and PASS are limited to a safe character set because the value is
# written inside a double-quoted assignment in the generated (root) script.
# Anything else must be URL-encoded (e.g. "@" -> %40, ":" -> %3A).
readonly PROXY_EXAMPLE="socks5://user:pass@host:2030"

# Global curl arguments for the proxy (filled by set_proxy_args).
PROXY_ARGS=()

# Returns 0 if $1 is a valid socks5://USER:PASS@HOST:PORT string.
validate_socks5_proxy() {
  local p="${1:-}"
  local re='^socks5://([A-Za-z0-9._~%+=!*-]+):([A-Za-z0-9._~%+=!*-]+)@([A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?):([0-9]{1,5})$'
  [[ "$p" =~ $re ]] || return 1
  local port="${BASH_REMATCH[5]}"
  (( 10#$port >= 1 && 10#$port <= 65535 ))
}

# socks5://user:pass@host:port  ->  socks5://user:****@host:port
mask_proxy() {
  printf '%s' "${1:-}" | sed -E 's#^(socks5://[^:]+):[^@]*@#\1:****@#'
}

# curl needs socks5h:// so that the *proxy* resolves api.telegram.org.
# With plain socks5:// curl resolves DNS locally, which fails or returns
# bogus answers on networks where Telegram is filtered.
proxy_to_curl_url() {
  printf '%s' "${1:-}" | sed -E 's#^socks5://#socks5h://#'
}

# Fill PROXY_ARGS for curl ("" => no proxy => empty array).
set_proxy_args() {
  PROXY_ARGS=()
  if [[ -n "${1:-}" ]]; then
    PROXY_ARGS=(--connect-timeout 15 --max-time 30 --proxy "$(proxy_to_curl_url "$1")")
  fi
}

# Send a test message. Prints the HTTP status code ("000" = network failure).
# Never aborts the caller, even with `set -e`, when curl cannot connect.
telegram_test_message() {
  local token="$1" chat="$2" topic="${3:-}" proxy="${4:-}"
  local response
  local args=(
    -s -o /dev/null -w "%{http_code}" -X POST
    "https://api.telegram.org/bot${token}/sendMessage"
    -d chat_id="$chat"
    -d text="Hi from ${PROJECT_NAME} (test message)."
  )
  if [[ -n "$topic" ]]; then
    args+=(-d message_thread_id="$topic")
  fi
  set_proxy_args "$proxy"
  response=$(curl "${args[@]}" ${PROXY_ARGS[@]+"${PROXY_ARGS[@]}"}) || response="000"
  printf '%s' "$response"
}

# Check that api.telegram.org is reachable through the proxy.
# Prints the HTTP status code ("000" = unreachable).
test_telegram_via_proxy() {
  local proxy="$1" response
  set_proxy_args "$proxy"
  response=$(curl -s -o /dev/null -w "%{http_code}" \
    ${PROXY_ARGS[@]+"${PROXY_ARGS[@]}"} "https://api.telegram.org/") || response="000"
  printf '%s' "$response"
}

# Interactive prompt. Sets the global TELEGRAM_PROXY ("" = connect directly).
ask_telegram_proxy() {
  TELEGRAM_PROXY=""

  echo ""
  menu_header
  ui_row "  ${C[c]}TELEGRAM PROXY (SOCKS5)${C[reset]}"
  ui_separator
  ui_row "  ${C[w]}Is Telegram blocked on this server?${C[reset]}"
  ui_row "  ${C[d]}Route it through a SOCKS5 proxy.${C[reset]}"
  ui_separator
  item 1 "No, connect directly"
  item 2 "Yes, use a SOCKS5 proxy"
  menu_footer
  echo ""

  local pchoice
  while true; do
    input "Use a proxy for Telegram? (1-2): " pchoice
    case "$pchoice" in
      1) success "Connecting to Telegram directly."; return 0 ;;
      2) break ;;
      *) wrong "Invalid option." ;;
    esac
  done

  echo ""
  print "Format:  socks5://USERNAME:PASSWORD@HOST:PORT"
  print "Example: ${PROXY_EXAMPLE}"
  print "Special chars in user/pass must be URL-encoded."
  echo ""

  local p code act
  while true; do
    input "Enter SOCKS5 proxy: " p

    if [[ -z "$p" ]]; then
      wrong "Proxy cannot be empty."
      continue
    fi
    if ! validate_socks5_proxy "$p"; then
      wrong "Invalid format. It must be socks5://user:pass@host:port"
      continue
    fi

    log "Testing Telegram connection through the proxy..."
    code=$(test_telegram_via_proxy "$p")

    if [[ "$code" != "000" ]]; then
      TELEGRAM_PROXY="$p"
      success "Proxy works: $(mask_proxy "$p")"
      return 0
    fi

    wrong "Could not reach Telegram through this proxy."
    input "[r] re-enter   [s] save anyway   [n] no proxy: " act
    case "${act,,}" in
      s)
        TELEGRAM_PROXY="$p"
        warn "Proxy saved without a successful test: $(mask_proxy "$p")"
        return 0
        ;;
      n)
        success "Proxy disabled. Connecting directly."
        return 0
        ;;
      *) ;;   # anything else: ask again
    esac
  done
}

#######################################
#             Main menu               #
#######################################

menu() {
  local dep_sentinel="/var/lib/novabackuper/.deps_installed"
  if [[ ! -f "$dep_sentinel" ]]; then
    install_dependencies
    mkdir -p "$(dirname "$dep_sentinel")"
    touch "$dep_sentinel"
  fi

  while true; do
    clear
    menu_header
    ui_title "$PROJECT_NAME"
    ui_title "$VERSION"
    ui_separator
    item 1 "Install NovaBackuper for x-ui"
    item 2 "Edit existing backup"
    item 3 "Update NovaBackuper"
    item 4 "Remove all backup scripts"
    item 5 "Run all backup scripts"
    item 6 "Update OS packages"
    ui_separator
    item 0 "Exit"
    menu_footer
    echo ""
    input "Choose an option:" choice

    case $choice in
      0)
        print "Thank you for using ${PROJECT_NAME} by ${OWNER}. Goodbye!"
        exit 0
        ;;
      1)
        start_backup
        ;;
      2)
        edit_backup
        ;;
      3)
        update_novabackuper
        ;;
      4)
        cleanup_backups
        ;;
      5)
        run_all_backup_scripts
        ;;
      6)
        update_os
        confirm
        ;;
      *)
        wrong "Invalid option, please select a valid number!"
        ;;
    esac
  done
}
cleanup_backups() {
  clear
  menu_header
  ui_row "  ${C[r]}REMOVE ALL SCRIPTS${C[reset]}                            "
  ui_row "  ${C[d]}${BOX_V}${C[reset]}  ${C[w]}This will delete all backup${C[reset]}            "
  ui_row "  ${C[d]}${BOX_V}${C[reset]}  ${C[w]}scripts and cron jobs.${C[reset]}                "
  menu_footer
  echo ""

  rm -rf /root/*"$SCRIPT_SUFFIX" /root/*"$TAG"* /root/*_backuper.sh

  crontab -l 2>/dev/null | grep -v "$SCRIPT_SUFFIX" | crontab - || true

  success "All NovaBackuper scripts and cron jobs have been removed."
  sleep 1
}

run_all_backup_scripts() {
  local failed=0
  local skipped=0
  local succeeded=0

  clear
  menu_header
  ui_row "  ${C[c]}RUN ALL BACKUPS${C[reset]}                              "
  ui_row "  ${C[d]}${BOX_V}${C[reset]}  ${C[w]}Executing all backup scripts${C[reset]}           "
  menu_footer
  echo ""

  if compgen -G "/root/*${SCRIPT_SUFFIX}" > /dev/null; then
    for script in /root/*${SCRIPT_SUFFIX}; do
      log "Running backup script: $script"

      bash "$script"
      rc=$?

      if [ "$rc" -eq 0 ]; then
        succeeded=$((succeeded + 1))
      elif [ "$rc" -eq 75 ]; then
        skipped=$((skipped + 1))
        warn "Skipped (not due yet): $script"
      else
        failed=$((failed + 1))
        warn "Backup script failed (exit $rc): $script"
      fi
    done

    if [ "$failed" -gt 0 ]; then
      warn "Finished: ${succeeded} succeeded, ${skipped} skipped (not due), ${failed} failed."
    else
      if [ "$succeeded" -gt 0 ]; then
        success "Finished: ${succeeded} succeeded, ${skipped} skipped (not due), ${failed} failed."
      else
        warn "Finished: 0 succeeded, ${skipped} skipped (not due), 0 failed."
        warn "Nothing was sent because all scripts were not due yet."
      fi
    fi
  else
    warn "No backup scripts found in /root directory"
  fi

  confirm
}

#######################################
#          Edit backup (real editor)  #
#######################################

edit_backup() {
  clear
  menu_header
  ui_row "  ${C[c]}EDIT EXISTING BACKUP${C[reset]}                       "
  menu_footer
  echo ""

  local scripts=()
  local path

  for path in /root/_*"${SCRIPT_SUFFIX}"; do
    [[ -f "$path" ]] || continue
    scripts+=("$path")
  done

  if (( ${#scripts[@]} == 0 )); then
    warn "No existing ${PROJECT_NAME} scripts found in /root."
    confirm
    return
  fi

  print "Available backup scripts:"
  echo ""
  local idx
  for idx in "${!scripts[@]}"; do
    local base remark
    base=$(basename "${scripts[$idx]}")
    remark=${base#_}
    remark=${remark%"$SCRIPT_SUFFIX"}
    echo -e "  ${C[d]}${BOX_V}${C[reset]}  ${C[c]}$((idx + 1))${C[reset]} ${C[d]}│${C[reset]} ${C[w]}${remark}${C[reset]} ${C[d]}${base}${C[reset]}  ${C[d]}${BOX_V}${C[reset]}"
  done
  echo ""
  local choice
  while true; do
    input "Select a script to edit (1-${#scripts[@]}): " choice
    if ! [[ "$choice" =~ ^[0-9]+$ ]] || (( choice < 1 || choice > ${#scripts[@]} )); then
      wrong "Invalid selection."
    else
      break
    fi
  done

  local selected
  selected="${scripts[$((choice - 1))]}"

  # Show profile editor menu
  _profile_editor "$selected"
}

# Read a placeholder value from the generated script
_read_script_value() {
  local script="$1" placeholder="$2"
  grep -m1 "^${placeholder}=" "$script" 2>/dev/null | cut -d'"' -f2 || echo ""
}

# Replace a placeholder value in the generated script (in-place)
_set_script_value() {
  local script="$1" placeholder="$2" new_value="$3"
  sed -i "s|^${placeholder}=.*|${placeholder}=\"$(sed_escape "${new_value}")\"|" "$script"
}

_profile_editor() {
  local script="$1"

  while true; do
    # Read current values for display
    local cur_remark cur_interval cur_tz cur_tg_token cur_tg_chat cur_tg_topic
    local cur_dest cur_local_path cur_encrypt cur_enc_password cur_proxy proxy_state
    cur_remark=$(_read_script_value "$script" "REMARK")
    cur_interval=$(_read_script_value "$script" "INTERVAL_MINUTES")
    cur_tz=$(_read_script_value "$script" "TIMEZONE")
    cur_tg_token=$(_read_script_value "$script" "TELEGRAM_BOT_TOKEN")
    cur_tg_chat=$(_read_script_value "$script" "TELEGRAM_CHAT_ID")
    cur_tg_topic=$(_read_script_value "$script" "TELEGRAM_TOPIC_ID")
    cur_dest=$(_read_script_value "$script" "DESTINATION")
    cur_local_path=$(_read_script_value "$script" "LOCAL_DEST_PATH")
    cur_encrypt=$(_read_script_value "$script" "ENCRYPT_ENABLED")
    cur_proxy=$(_read_script_value "$script" "TELEGRAM_PROXY")
    proxy_state="off"
    if [[ -n "$cur_proxy" ]]; then
      proxy_state="on"
    fi

    clear
    menu_header
    ui_row "  ${C[c]}PROFILE EDITOR${C[reset]}                           "
    ui_row "  ${C[d]}$(basename "$script")${C[reset]}                          "
    ui_separator
    ui_row "  ${C[w]}Current profile: ${C[c]}${cur_remark}${C[reset]}                "
    echo -e "${C[d]}${BOX_V}${C[reset]}  ${C[d]}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_V}${C[reset]}"
    ui_row "  ${C[g]}1${C[reset]} ${C[d]}│${C[reset]} ${C[w]}Change Remark${C[reset]}       ${C[d]}[ ${C[c]}${cur_remark}${C[d]} ]${C[reset]}  "
    ui_row "  ${C[g]}2${C[reset]} ${C[d]}│${C[reset]} ${C[w]}Change Interval${C[reset]}     ${C[d]}[ ${C[c]}${cur_interval} min${C[d]} ]${C[reset]}  "
    ui_row "  ${C[g]}3${C[reset]} ${C[d]}│${C[reset]} ${C[w]}Change Timezone${C[reset]}     ${C[d]}[ ${C[c]}${cur_tz}${C[d]} ]${C[reset]}  "
    ui_row "  ${C[g]}4${C[reset]} ${C[d]}│${C[reset]} ${C[w]}Change Telegram Settings${C[reset]}      "
    ui_row "  ${C[g]}5${C[reset]} ${C[d]}│${C[reset]} ${C[w]}Change Destination${C[reset]}  ${C[d]}[ ${C[c]}${cur_dest:-telegram}${C[d]} ]${C[reset]}  "
    ui_row "  ${C[g]}6${C[reset]} ${C[d]}│${C[reset]} ${C[w]}Change Encryption${C[reset]}   ${C[d]}[ ${C[c]}${cur_encrypt:-no}${C[d]} ]${C[reset]}  "
    ui_row "  ${C[g]}7${C[reset]} ${C[d]}│${C[reset]} ${C[w]}Change Telegram Proxy${C[reset]}  ${C[d]}[ ${C[c]}${proxy_state}${C[d]} ]${C[reset]}  "
    echo -e "${C[d]}${BOX_V}${C[reset]}${C[d]}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_B}${C[reset]}"
    ui_row "  ${C[g]}8${C[reset]} ${C[d]}│${C[reset]} ${C[g]}Save${C[reset]}                                   "
    ui_row "  ${C[r]}9${C[reset]} ${C[d]}│${C[reset]} ${C[r]}Cancel${C[reset]}                                 "
    menu_footer
    echo ""
    input "Choose an option:" opt

    case "$opt" in
      1)
        _edit_remark "$script" "$cur_remark"
        ;;
      2)
        _edit_interval "$script"
        ;;
      3)
        _edit_timezone "$script"
        ;;
      4)
        _edit_telegram "$script"
        ;;
      5)
        _edit_destination "$script"
        ;;
      6)
        _edit_encryption "$script"
        ;;
      7)
        _edit_proxy "$script"
        ;;
      8)
        success "Profile saved."
        sleep 1
        return
        ;;
      9)
        warn "Edit cancelled."
        sleep 1
        return
        ;;
      *)
        wrong "Invalid option."
        ;;
    esac
  done
}

_edit_remark() {
  local script="$1" old_remark="$2"

  while true; do
    input "New remark (current: ${old_remark}): " new_remark
    if ! [[ "$new_remark" =~ ^[a-zA-Z0-9_]+$ ]]; then
      wrong "Remark must contain only letters, numbers, or underscores."
    elif [ ${#new_remark} -lt 3 ]; then
      wrong "Remark must be at least 3 characters long."
    elif [ "$new_remark" = "$old_remark" ]; then
      warn "Same remark, nothing changed."
      break
    elif [ -e "/root/_${new_remark}${SCRIPT_SUFFIX}" ]; then
      wrong "File _${new_remark}${SCRIPT_SUFFIX} already exists. Choose a different remark."
    else
      # Rename the script file
      local new_script="/root/_${new_remark}${SCRIPT_SUFFIX}"
      _set_script_value "$script" "REMARK" "$new_remark"
      mv "$script" "$new_script"
      # Update cron entry
      crontab -l 2>/dev/null | sed "s|${script}|${new_script}|g" | crontab - || true
      success "Remark changed to: ${new_remark}. Script renamed."
      sleep 1
      return
    fi
  done
}

_edit_interval() {
  local script="$1"

  while true; do
    input "New interval in minutes (1-1440): " minutes
    if ! [[ "$minutes" =~ ^[0-9]+$ ]]; then
      wrong "Please enter a valid number."
    elif [ "$minutes" -lt 1 ] || [ "$minutes" -gt 1440 ]; then
      wrong "Number must be between 1 and 1440."
    else
      break
    fi
  done

  _set_script_value "$script" "INTERVAL_MINUTES" "$minutes"

  # Recalculate cron base frequency
  local cron_base
  if [ "$minutes" -lt 5 ]; then
    cron_base=1
  else
    cron_base=5
  fi
  local new_timer="*/${cron_base} * * * *"

  # Update cron: replace old entry for this script
  (crontab -l 2>/dev/null | grep -vF "$script" || true; echo "$new_timer $script") | crontab -

  success "Interval updated to ${minutes} min. Cron: ${new_timer}"
  sleep 1
}

_edit_timezone() {
  local script="$1"

  while true; do
    input "New timezone (e.g. Asia/Tehran, UTC): " new_tz
    if [[ -z "$new_tz" ]]; then
      wrong "Timezone cannot be empty."
    elif TZ="$new_tz" date >/dev/null 2>&1; then
      break
    else
      wrong "Invalid timezone. Example: Asia/Tehran, Europe/Berlin, America/New_York"
    fi
  done

  _set_script_value "$script" "TIMEZONE" "$new_tz"
  success "Timezone updated to: ${new_tz}"
  sleep 1
}

_edit_telegram() {
  local script="$1"

  echo ""
  menu_header
  ui_row "  ${C[c]}TELEGRAM SETTINGS${C[reset]}                           "
  echo -e "${C[d]}${BOX_V}${C[reset]}${C[d]}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_B}${C[reset]}"
  ui_row "  ${C[d]}${BOX_V}${C[reset]}  ${C[w]}Bot token, Chat ID, Topic ID${C[reset]}          "
  menu_footer
  echo ""

  # Token
  local new_token
  while true; do
    input "New bot token: " new_token
    if [[ -z "$new_token" ]]; then
      wrong "Bot token cannot be empty!"
    elif [[ ! "$new_token" =~ ^[0-9]+:[a-zA-Z0-9_-]{35,}$ ]]; then
      wrong "Invalid bot token format!"
    else
      break
    fi
  done

  # Chat ID
  local new_chat
  while true; do
    input "New chat ID: " new_chat
    if [[ -z "$new_chat" ]]; then
      wrong "Chat ID cannot be empty!"
    elif [[ ! "$new_chat" =~ ^-?[0-9]+$ ]]; then
      wrong "Invalid chat ID format!"
    else
      break
    fi
  done

  # Topic ID
  local new_topic
  while true; do
    input "New topic ID (Press Enter to skip): " new_topic
    if [[ -z "$new_topic" ]]; then
      new_topic=""
      break
    elif [[ ! "$new_topic" =~ ^[0-9]+$ ]]; then
      wrong "Invalid topic ID format! Must be a number."
    else
      break
    fi
  done

  # Validate (through the profile's proxy, if it has one)
  log "Validating Telegram credentials..."
  local response cur_proxy
  cur_proxy=$(_read_script_value "$script" "TELEGRAM_PROXY")
  response=$(telegram_test_message "$new_token" "$new_chat" "$new_topic" "$cur_proxy")

  if [[ "$response" -ne 200 ]]; then
    if [[ "$response" == "000" ]]; then
      wrong "Telegram is unreachable. Check the network or the proxy."
    fi
    wrong "Telegram validation failed (HTTP $response). Settings not saved."
    sleep 2
    return
  fi

  _set_script_value "$script" "TELEGRAM_BOT_TOKEN" "$new_token"
  _set_script_value "$script" "TELEGRAM_CHAT_ID"   "$new_chat"
  _set_script_value "$script" "TELEGRAM_TOPIC_ID"  "$new_topic"
  success "Telegram settings updated."
  sleep 1
}

_edit_proxy() {
  local script="$1"

  # Profiles generated by older versions have no proxy support in their
  # sending code, so changing the value there would silently do nothing.
  if ! grep -q '^TELEGRAM_PROXY=' "$script" 2>/dev/null; then
    wrong "This profile was created by an older version"
    wrong "without proxy support. Remove it and install again."
    sleep 3
    return
  fi

  ask_telegram_proxy
  _set_script_value "$script" "TELEGRAM_PROXY" "$TELEGRAM_PROXY"

  if [[ -n "$TELEGRAM_PROXY" ]]; then
    success "Telegram proxy saved: $(mask_proxy "$TELEGRAM_PROXY")"
  else
    success "Telegram proxy disabled."
  fi
  sleep 1
}

_edit_destination() {
  local script="$1"

  echo ""
  menu_header
  ui_row "  ${C[c]}BACKUP DESTINATION${C[reset]}                         "
  echo -e "${C[d]}${BOX_V}${C[reset]}${C[d]}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_B}${C[reset]}"
  ui_row "  ${C[g]}1${C[reset]} ${C[d]}│${C[reset]} ${C[w]}Telegram${C[reset]}                            "
  ui_row "  ${C[g]}2${C[reset]} ${C[d]}│${C[reset]} ${C[w]}Local Folder${C[reset]}                        "
  ui_row "  ${C[g]}3${C[reset]} ${C[d]}│${C[reset]} ${C[w]}Telegram + Local Folder${C[reset]}            "
  menu_footer
  echo ""

  local dchoice
  while true; do
    input "Select destination (1-3): " dchoice
    case "$dchoice" in
      1) DESTINATION="telegram";  break ;;
      2) DESTINATION="local";     break ;;
      3) DESTINATION="both";      break ;;
      *) wrong "Invalid option." ;;
    esac
  done

  local local_path=""
  if [[ "$DESTINATION" == "local" || "$DESTINATION" == "both" ]]; then
    while true; do
      input "Destination path: " local_path
      if [[ -z "$local_path" ]]; then
        wrong "Path cannot be empty."
      elif [[ ! -d "$local_path" ]]; then
        wrong "Directory does not exist: $local_path"
      elif [[ ! -w "$local_path" ]]; then
        wrong "Directory is not writable: $local_path"
      else
        break
      fi
    done
  fi

  _set_script_value "$script" "DESTINATION"      "$DESTINATION"
  _set_script_value "$script" "LOCAL_DEST_PATH"  "$local_path"
  success "Destination updated to: ${DESTINATION}"
  sleep 1
}

_edit_encryption() {
  local script="$1"

  echo ""
  menu_header
  ui_row "  ${C[c]}ENCRYPTION SETTINGS${C[reset]}                         "
  echo -e "${C[d]}${BOX_V}${C[reset]}${C[d]}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_B}${C[reset]}"
  ui_row "  ${C[g]}1${C[reset]} ${C[d]}│${C[reset]} ${C[w]}No${C[reset]}                                   "
  ui_row "  ${C[g]}2${C[reset]} ${C[d]}│${C[reset]} ${C[w]}Yes${C[reset]}                                  "
  menu_footer
  echo ""

  local echoice
  while true; do
    input "Enable backup encryption? (1-2): " echoice
    case "$echoice" in
      1) ENCRYPT_ENABLED="no";  break ;;
      2) ENCRYPT_ENABLED="yes"; break ;;
      *) wrong "Invalid option." ;;
    esac
  done

  local enc_password=""
  local enc_tool=""
  if [[ "$ENCRYPT_ENABLED" == "yes" ]]; then
    enc_tool=$(require_encrypt_tool)

    while true; do
      input_secret "Encryption password: " enc_password
      if [[ -z "$enc_password" ]]; then
        wrong "Password cannot be empty."
        continue
      fi
      local enc_confirm
      input_secret "Confirm password: " enc_confirm
      if [[ "$enc_password" != "$enc_confirm" ]]; then
        wrong "Passwords do not match. Try again."
      else
        break
      fi
    done
  fi

  _set_script_value "$script" "ENCRYPT_ENABLED"   "$ENCRYPT_ENABLED"
  _set_script_value "$script" "ENCRYPT_TOOL"      "$enc_tool"
  _set_script_value "$script" "ENCRYPT_PASSWORD"  "$enc_password"
  success "Encryption settings updated."
  sleep 1
}

update_novabackuper() {
  clear
  menu_header
  ui_row "  ${C[c]}UPDATE${C[reset]}                                  "
  menu_footer
  echo ""

  local url="https://github.com/power0matin/NovaBackuper/raw/master/nova-backuper.sh"
  local checksum_url="${url}.sha256"
  local target="/root/nova-backuper.sh"

  print "Downloading latest ${PROJECT_NAME}..."
  if ! curl -fsSL "$url" -o "${target}.tmp"; then
    wrong "Failed to download latest script. Please check your network or GitHub access."
    rm -f "${target}.tmp" 2>/dev/null || true
    confirm
    return
  fi

  # Verify integrity before ever executing the downloaded file as root.
  # If a checksum file isn't published yet, warn loudly rather than fail silently.
  if curl -fsSL "$checksum_url" -o "${target}.sha256.tmp" 2>/dev/null; then
    local expected actual
    expected="$(awk '{print $1}' "${target}.sha256.tmp" | head -n1)"
    actual="$(sha256sum "${target}.tmp" | awk '{print $1}')"
    rm -f "${target}.sha256.tmp"

    if [[ -z "$expected" || "$expected" != "$actual" ]]; then
      wrong "Checksum verification FAILED. Refusing to run the downloaded update."
      wrong "Expected: ${expected:-<none>}  Actual: ${actual}"
      rm -f "${target}.tmp"
      confirm
      return
    fi
    success "Checksum verified."
  else
    warn "No checksum file found at ${checksum_url} — skipping integrity check."
    warn "Consider publishing a .sha256 alongside releases for verified updates."
  fi

  mv "${target}.tmp" "$target"
  chmod 700 "$target"
  success "NovaBackuper updated at: $target"
  print ""
  print "Restarting with the new version..."
  sleep 1
  exec bash "$target"
}

#######################################
#         Interactive wizard          #
#######################################

start_backup() {
  generate_remark
  generate_timer
  check_xui
  telegram_or_destination_progress
  ask_encryption
  generate_script
}

generate_remark() {
  clear
  menu_header
  ui_row "  ${C[c]}STEP 1/5 - REMARK${C[reset]}                            "
  ui_row "  ${C[d]}${BOX_V}${C[reset]}  ${C[w]}Backup file name identifier${C[reset]}           "
  menu_footer
  echo ""
  print "e.g., main, panel, prod_xui"
  echo ""

  while true; do
    input "Enter a remark: " REMARK

    if ! [[ "$REMARK" =~ ^[a-zA-Z0-9_]+$ ]]; then
      wrong "Remark must contain only letters, numbers, or underscores."
    elif [ ${#REMARK} -lt 3 ]; then
      wrong "Remark must be at least 3 characters long."
    elif [ -e "/root/_${REMARK}${SCRIPT_SUFFIX}" ]; then
      wrong "File _${REMARK}${SCRIPT_SUFFIX} already exists. Choose a different remark."
    else
      success "Backup remark: $REMARK"
      break
    fi
  done
  sleep 1
}

generate_timer() {
  clear
  menu_header
  ui_row "  ${C[c]}STEP 2/5 - TIMER${C[reset]}                             "
  ui_row "  ${C[d]}${BOX_V}${C[reset]}  ${C[w]}Backup interval in minutes${C[reset]}           "
  menu_footer
  echo ""
  print "Safe cron schedule + internal interval gate for exact timing."
  echo ""

  while true; do
    input "Enter the number of minutes (1-1440): " minutes

    if ! [[ "$minutes" =~ ^[0-9]+$ ]]; then
      wrong "Please enter a valid number."
    elif [ "$minutes" -lt 1 ] || [ "$minutes" -gt 1440 ]; then
      wrong "Number must be between 1 and 1440."
    else
      break
    fi
  done

  INTERVAL_MINUTES="$minutes"

  # Cron base frequency (avoid running too often if interval is large)
  # If interval < 5 => every 1 minute; else every 5 minutes.
  if [ "$INTERVAL_MINUTES" -lt 5 ]; then
    CRON_BASE_MINUTES=1
  else
    CRON_BASE_MINUTES=5
  fi

  TIMER="*/${CRON_BASE_MINUTES} * * * *"
  success "Internal interval: every ${INTERVAL_MINUTES} minutes"
  success "Cron schedule: ${TIMER} (script will self-skip until interval is due)"
  sleep 1
}

check_xui() {
  clear
  menu_header
  ui_row "  ${C[c]}STEP 3/5 - X-UI PATH CHECK${C[reset]}                   "
  menu_footer
  echo ""

  local XUI_DB_FOLDER="/etc/x-ui"

  if [ ! -d "$XUI_DB_FOLDER" ]; then
    echo ""
    echo -e "  ${C[r]}Directory not found: ${XUI_DB_FOLDER}${C[reset]}"
    echo -e "  ${C[d]}Make sure x-ui is installed and config is /etc/x-ui${C[reset]}"
    echo ""
    error "Aborting."
  fi

  if [ ! -f "${XUI_DB_FOLDER}/x-ui.db" ]; then
    error "x-ui.db not found in $XUI_DB_FOLDER"
  fi

  success "x-ui directory detected: $XUI_DB_FOLDER"
  XUI_DB_FOLDER_GLOBAL="$XUI_DB_FOLDER"
  sleep 1
}

# Unified destination + telegram wizard
telegram_or_destination_progress() {
  clear
  menu_header
  ui_row "  ${C[c]}STEP 4/5 - BACKUP DESTINATION${C[reset]}               "
  echo -e "${C[d]}${BOX_V}${C[reset]}${C[d]}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_B}${C[reset]}"
  ui_row "  ${C[g]}1${C[reset]} ${C[d]}│${C[reset]} ${C[w]}Telegram${C[reset]}                            "
  ui_row "  ${C[g]}2${C[reset]} ${C[d]}│${C[reset]} ${C[w]}Local Folder${C[reset]}                        "
  ui_row "  ${C[g]}3${C[reset]} ${C[d]}│${C[reset]} ${C[w]}Telegram + Local Folder${C[reset]}            "
  menu_footer
  echo ""

  local dchoice
  while true; do
    input "Select destination (1-3): " dchoice
    case "$dchoice" in
      1) DESTINATION="telegram"; break ;;
      2) DESTINATION="local";    break ;;
      3) DESTINATION="both";     break ;;
      *) wrong "Invalid option." ;;
    esac
  done

  LOCAL_DEST_PATH=""
  if [[ "$DESTINATION" == "local" || "$DESTINATION" == "both" ]]; then
    while true; do
      input "Destination path: " LOCAL_DEST_PATH
      if [[ -z "$LOCAL_DEST_PATH" ]]; then
        wrong "Path cannot be empty."
      elif [[ ! -d "$LOCAL_DEST_PATH" ]]; then
        wrong "Directory does not exist: $LOCAL_DEST_PATH"
      elif [[ ! -w "$LOCAL_DEST_PATH" ]]; then
        wrong "Directory is not writable: $LOCAL_DEST_PATH"
      else
        break
      fi
    done
    success "Local destination: $LOCAL_DEST_PATH"
  fi

  if [[ "$DESTINATION" == "telegram" || "$DESTINATION" == "both" ]]; then
    telegram_progress
  else
    # No Telegram needed; set empty placeholders
    TELEGRAM_BOT_TOKEN=""
    TELEGRAM_CHAT_ID=""
    TELEGRAM_TOPIC_ID=""
    TELEGRAM_PROXY=""
    TIMEZONE="UTC"
    if command -v timedatectl >/dev/null 2>&1; then
      TIMEZONE=$(timedatectl show -p Timezone --value 2>/dev/null || echo "UTC")
    fi
    _ask_timezone
  fi

  sleep 1
}

_ask_timezone() {
  clear
  menu_header
  ui_row "  ${C[c]}TIMEZONE${C[reset]}                                  "
  menu_footer
  echo ""

  local default_tz="$TIMEZONE"
  while true; do
    input "Enter your timezone (e.g. Asia/Tehran) [default: ${default_tz}]: " USER_TZ
    if [[ -z "$USER_TZ" ]]; then
      USER_TZ="$default_tz"
      break
    elif TZ="$USER_TZ" date >/dev/null 2>&1; then
      break
    else
      wrong "Invalid timezone. Example: Asia/Tehran, Europe/Berlin, America/New_York"
    fi
  done
  TIMEZONE="$USER_TZ"
  success "Using timezone: $TIMEZONE"
}

telegram_progress() {
  clear
  menu_header
  ui_row "  ${C[c]}STEP 5/5 - TELEGRAM CONFIG${C[reset]}                  "
  ui_row "  ${C[d]}${BOX_V}${C[reset]}  ${C[w]}Bot token, Chat ID, Topic ID${C[reset]}          "
  menu_footer
  echo ""

  # Ask for the proxy first so the credential check below goes through it
  ask_telegram_proxy

  while true; do
    # Get bot token
    while true; do
      input "Enter the bot token: " BOT_TOKEN
      if [[ -z "$BOT_TOKEN" ]]; then
        wrong "Bot token cannot be empty!"
      elif [[ ! "$BOT_TOKEN" =~ ^[0-9]+:[a-zA-Z0-9_-]{35,}$ ]]; then
        wrong "Invalid bot token format!"
      else
        break
      fi
    done

    # Get chat ID
    while true; do
      input "Enter the chat ID: " CHAT_ID
      if [[ -z "$CHAT_ID" ]]; then
        wrong "Chat ID cannot be empty!"
      elif [[ ! "$CHAT_ID" =~ ^-?[0-9]+$ ]]; then
        wrong "Invalid chat ID format!"
      else
        break
      fi
    done

    while true; do
      input "Enter the topic ID (Press Enter to skip): " TOPIC_ID
      if [[ -z "$TOPIC_ID" ]]; then
        success "No topic ID provided. Messages will be sent to the main chat."
        TOPIC_ID=""
        break
      elif [[ ! "$TOPIC_ID" =~ ^[0-9]+$ ]]; then
        wrong "Invalid topic ID format! Must be a number."
      else
        success "Topic ID set: $TOPIC_ID"
        break
      fi
    done

    # Ask for timezone
    local default_tz="UTC"
    if command -v timedatectl >/dev/null 2>&1; then
      default_tz=$(timedatectl show -p Timezone --value 2>/dev/null || echo "UTC")
    fi

    while true; do
      input "Enter your timezone (e.g. Asia/Tehran for Tehran) [default: ${default_tz}]: " USER_TZ
      if [[ -z "$USER_TZ" ]]; then
        USER_TZ="$default_tz"
        break
      elif TZ="$USER_TZ" date >/dev/null 2>&1; then
        break
      else
        wrong "Invalid timezone. Example: Asia/Tehran, Europe/Berlin, America/New_York"
      fi
    done

    TIMEZONE="$USER_TZ"
    success "Using timezone: $TIMEZONE"

    # Validate bot token and chat ID (through the proxy, if one was set)
    log "Checking Telegram bot..."
    local response
    response=$(telegram_test_message "$BOT_TOKEN" "$CHAT_ID" "$TOPIC_ID" "$TELEGRAM_PROXY")

    if [[ "$response" -ne 200 ]]; then
      if [[ "$response" == "000" ]]; then
        wrong "Could not connect to Telegram. Check the network or the proxy."
      else
        wrong "Invalid bot token, chat ID, topic ID, or Telegram API error! (HTTP $response)"
      fi
    else
      success "Bot token and chat ID are valid."
      break
    fi
  done

  TELEGRAM_BOT_TOKEN="$BOT_TOKEN"
  TELEGRAM_CHAT_ID="$CHAT_ID"
  TELEGRAM_TOPIC_ID="$TOPIC_ID"

  success "Telegram configuration completed successfully."
  sleep 1
}

#######################################
#        Encryption wizard            #
#######################################

ask_encryption() {
  clear
  menu_header
  ui_row "  ${C[c]}ENCRYPTION${C[reset]}                                "
  ui_row "  ${C[d]}${BOX_V}${C[reset]}  ${C[w]}Enable backup encryption?${C[reset]}            "
  echo -e "${C[d]}${BOX_V}${C[reset]}${C[d]}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_H}${BOX_B}${C[reset]}"
  ui_row "  ${C[g]}1${C[reset]} ${C[d]}│${C[reset]} ${C[w]}No${C[reset]}                                   "
  ui_row "  ${C[g]}2${C[reset]} ${C[d]}│${C[reset]} ${C[w]}Yes${C[reset]}                                  "
  menu_footer
  echo ""

  local echoice
  while true; do
    input "Select option (1-2): " echoice
    case "$echoice" in
      1) ENCRYPT_ENABLED="no";  break ;;
      2) ENCRYPT_ENABLED="yes"; break ;;
      *) wrong "Invalid option." ;;
    esac
  done

  ENCRYPT_TOOL=""
  ENCRYPT_PASSWORD=""

  if [[ "$ENCRYPT_ENABLED" == "yes" ]]; then
    ENCRYPT_TOOL=$(require_encrypt_tool)
    log "Encryption tool: ${ENCRYPT_TOOL}"

    while true; do
      input_secret "Encryption password: " ENCRYPT_PASSWORD
      if [[ -z "$ENCRYPT_PASSWORD" ]]; then
        wrong "Password cannot be empty."
        continue
      fi
      local enc_confirm
      input_secret "Confirm password: " enc_confirm
      if [[ "$ENCRYPT_PASSWORD" != "$enc_confirm" ]]; then
        wrong "Passwords do not match. Try again."
      else
        break
      fi
    done

    success "Encryption enabled using ${ENCRYPT_TOOL} (AES-256)."
  else
    success "Encryption disabled."
  fi
  sleep 1
}

#######################################
#           Script generator          #
#######################################

# Escape replacement text for sed (handles &, | and backslashes safely)
sed_escape() {
  printf '%s' "$1" | sed -e 's/[\\/&|]/\\&/g'
}

generate_script() {
  clear
  local BACKUP_PATH="/root/_${REMARK}${SCRIPT_SUFFIX}"

  log "Generating backup script: $BACKUP_PATH"

  cat <<'EOL' > "$BACKUP_PATH"
#!/usr/bin/env bash
set -Eeuo pipefail

# Auto-generated by NovaBackuper
# Remark: __REMARK__

ip=$(hostname -I | awk '{print $1}')
timestamp=$(date +%m%d-%H%M)

REMARK="__REMARK__"
PROJECT_NAME="__PROJECT_NAME__"
VERSION="__VERSION__"

TAG="__TAG__"
BACKUP_SUFFIX="__BACKUP_SUFFIX__"
SPLIT_SIZE="__SPLIT_SIZE__"

XUI_DB_DIR="__XUI_DB_DIR__"
TIMEZONE="__TIMEZONE__"

TELEGRAM_BOT_TOKEN="__TG_BOT__"
TELEGRAM_CHAT_ID="__TG_CHAT__"
TELEGRAM_TOPIC_ID="__TG_TOPIC__"
TELEGRAM_PROXY="__TG_PROXY__"

DESTINATION="__DESTINATION__"
LOCAL_DEST_PATH="__LOCAL_DEST_PATH__"

ENCRYPT_ENABLED="__ENCRYPT_ENABLED__"
ENCRYPT_TOOL="__ENCRYPT_TOOL__"
ENCRYPT_PASSWORD="__ENCRYPT_PASSWORD__"

INTERVAL_MINUTES="__INTERVAL_MINUTES__"
FORCE_RUN="${FORCE_RUN:-0}"

backup_base="/root/${timestamp}_${REMARK}${TAG}"
backup_name="/root/${timestamp}_${REMARK}${BACKUP_SUFFIX}"

LOG_DIR="/var/log/novabackuper"
LOG_FILE="${LOG_DIR}/${REMARK}.log"
mkdir -p "$LOG_DIR" 2>/dev/null || true

log() {
  local line
  line="[$(date '+%Y-%m-%d %H:%M:%S')] $*"
  echo "$line"
  echo "$line" >> "$LOG_FILE" 2>/dev/null || true
}

STATE_DIR="/var/lib/novabackuper"
LAST_RUN_FILE="${STATE_DIR}/${REMARK}.last_run"
LOCK_DIR="${STATE_DIR}/${REMARK}.lockdir"

mkdir -p "$STATE_DIR"

should_run_now() {
  local now last
  now=$(date +%s)

  if [ "${FORCE_RUN}" = "1" ]; then
    log "Force run enabled: bypassing interval gate."
    return 0
  fi

  if [ -f "$LAST_RUN_FILE" ]; then
    last=$(cat "$LAST_RUN_FILE" 2>/dev/null || echo 0)
    if [[ "$last" =~ ^[0-9]+$ ]]; then
      if (( now - last < INTERVAL_MINUTES * 60 )); then
        log "Skip: not due yet (interval ${INTERVAL_MINUTES}m)."
        return 75   # special code: not due
      fi
    fi
  fi

  return 0
}

acquire_lock() {
  if mkdir "$LOCK_DIR" 2>/dev/null; then
    trap 'rm -rf -- "$LOCK_DIR" "${snapshot_dir:-}" 2>/dev/null || true' EXIT
    return 0
  fi
  log "Skip: another backup run is in progress."
  return 1
}

acquire_lock || exit 0

should_run_now
run_rc=$?
if [ "$run_rc" -ne 0 ]; then
  exit "$run_rc"
fi

# Build caption dynamically at runtime
CAPTION="$(cat <<EOF
<b>🛡 ${PROJECT_NAME}</b>

🕒 <b>Time:</b> $(TZ="${TIMEZONE}" date '+%Y-%m-%d %H:%M:%S %:z') (<code>${TIMEZONE}</code>)
🖥 <b>Host:</b> <code>$(hostname)</code> [<code>${ip}</code>]
📦 <b>Backup ID:</b> <code>${timestamp}_${REMARK}</code>
📚 <b>Scope:</b> x-ui database (<code>x-ui.db</code> / <code>x-ui.db-wal</code> / <code>x-ui.db-shm</code>)
EOF
)"

CAPTION="$(printf '%s' "$CAPTION" | sed -e '1{/^[[:space:]]*$/d;}' -e '${/^[[:space:]]*$/d;}')"

reply_markup='{"inline_keyboard":[[{"text":"📦 GitHub","url":"https://github.com/power0matin/NovaBackuper"},{"text":"👨‍💻 Developer","url":"https://github.com/power0matin"}]]}'

# Clean up old backup files (only specific backup files)
cd /root
shopt -s nullglob
for old in /root/*_"${REMARK}${TAG}"*; do
  rm -f -- "$old" 2>/dev/null || true
done
shopt -u nullglob

# Ensure x-ui database files exist
if [ ! -f "${XUI_DB_DIR}/x-ui.db" ]; then
  log "x-ui.db not found in ${XUI_DB_DIR}. Aborting."
  exit 1
fi

# SQLite's online backup API reads the main database and committed WAL
# frames as one consistent snapshot. Never archive independently copied WAL/SHM.
if ! command -v python3 >/dev/null 2>&1; then
  log "python3 is required for a consistent SQLite backup."
  exit 1
fi

snapshot_dir="$(mktemp -d /root/.novabackuper-snapshot.XXXXXX)"
chmod 700 "$snapshot_dir"
snapshot_db="$snapshot_dir/x-ui.db"

if ! python3 - "$XUI_DB_DIR/x-ui.db" "$snapshot_db" <<'PY'
import sqlite3
import sys
from pathlib import Path

source_path, snapshot_path = sys.argv[1:3]
source = None
target = None
try:
    source_uri = Path(source_path).resolve().as_uri() + "?mode=ro"
    source = sqlite3.connect(source_uri, uri=True, timeout=30)
    target = sqlite3.connect(snapshot_path, timeout=30)
    source.backup(target, pages=256, sleep=0.1)
    target.commit()
    check = target.execute("PRAGMA integrity_check").fetchone()
    if not check or check[0] != "ok":
        raise RuntimeError(f"SQLite integrity_check failed: {check!r}")
except Exception as exc:
    print(f"SQLite snapshot failed: {exc}", file=sys.stderr)
    raise SystemExit(1)
finally:
    if target is not None:
        target.close()
    if source is not None:
        source.close()
PY
then
  log "Failed to create a consistent SQLite snapshot. Aborting."
  exit 1
fi

chmod 600 "$snapshot_db"
db_files=("x-ui.db")
log "Created and integrity-checked SQLite snapshot: $snapshot_db"

# ---- Create archive (with optional encryption) ----
if [[ "${ENCRYPT_ENABLED}" == "yes" ]]; then
  if [[ "${ENCRYPT_TOOL}" == "7z" ]]; then
    # 7z produces a single encrypted archive; split afterwards if needed
    local_archive="/root/${timestamp}_${REMARK}${TAG}enc.7z"
    log "Creating encrypted archive (7z): ${local_archive}"
    if ! (cd "$snapshot_dir" && 7z a -mhe=on -mx=9 "-p${ENCRYPT_PASSWORD}" "$local_archive" "${db_files[@]}"); then
      log "Failed to create encrypted 7z archive. Aborting."
      exit 1
    fi
    # For Telegram multi-part support, split with zip-style naming using split
    # We use the 7z archive directly (single file, typically small for x-ui db)
    backup_files=( "$local_archive" )
  else
    # zip -e fallback (password-protected zip)
    enc_zip="/root/${timestamp}_${REMARK}${TAG}enc.zip"
    log "Creating encrypted archive (zip): ${enc_zip}"
    if ! (cd "$snapshot_dir" && zip -9 -e --password "${ENCRYPT_PASSWORD}" "$enc_zip" "${db_files[@]}"); then
      log "Failed to create encrypted zip archive. Aborting."
      exit 1
    fi
    backup_files=( "$enc_zip" )
  fi
else
  # Plain zip with split support
  log "Creating backup archive: ${backup_name}"
  if ! (cd "$snapshot_dir" && zip -9 -s "${SPLIT_SIZE}" "$backup_name" "${db_files[@]}"); then
    log "Failed to compress ${REMARK} files. Please check the server."
    exit 1
  fi
  shopt -s nullglob
  backup_files=( "${backup_base}"* )
  shopt -u nullglob
fi

if [ "${#backup_files[@]}" -eq 0 ]; then
  log "Backup file not found after creation. Aborting."
  exit 1
fi

# ---- Deliver backup ----

send_to_telegram() {
  local FILE="$1"
  log "Sending file to Telegram: $FILE"

  local curl_args=(
    -s
    -o /tmp/tg_resp.json
    -w "%{http_code}"
    -F "chat_id=${TELEGRAM_CHAT_ID}"
  )

  if [ -n "${TELEGRAM_TOPIC_ID}" ]; then
    curl_args+=( -F "message_thread_id=${TELEGRAM_TOPIC_ID}" )
  fi

  # Optional SOCKS5 proxy (for servers where Telegram is blocked).
  # socks5h:// lets the proxy resolve api.telegram.org, so local DNS
  # filtering cannot break the connection.
  if [ -n "${TELEGRAM_PROXY}" ]; then
    local proxy_url
    proxy_url="$(printf '%s' "${TELEGRAM_PROXY}" | sed -E 's#^socks5://#socks5h://#')"
    curl_args+=( --connect-timeout 30 --proxy "${proxy_url}" )
    log "Using SOCKS5 proxy for Telegram."
  fi

  curl_args+=(
    -F "document=@${FILE}"
    --form-string "caption=${CAPTION}"
    -F "parse_mode=HTML"
    --form-string "reply_markup=${reply_markup}"
    "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendDocument"
  )

  rm -f /tmp/tg_resp.json 2>/dev/null || true

  # If curl itself fails (proxy down, timeout...) report it instead of
  # letting `set -e` kill the script silently.
  local response
  response="$(curl "${curl_args[@]}")" || response="000"

  if [[ "$response" -eq 200 ]]; then
    log "Backup part sent successfully: $FILE"
  else
    log "Telegram HTTP status: $response"
    if [[ "$response" == "000" ]]; then
      log "Could not connect to Telegram (check network / proxy)."
    fi
    log "Telegram response body:"
    cat /tmp/tg_resp.json 2>/dev/null || true
    log "Failed to send ${REMARK} backup part: $FILE"
    exit 1
  fi
}

copy_to_local() {
  local FILE="$1"
  if [[ -z "${LOCAL_DEST_PATH}" ]]; then
    log "Local destination path not set. Aborting local copy."
    exit 1
  fi
  log "Copying file to local destination: ${LOCAL_DEST_PATH}"
  if ! cp "$FILE" "${LOCAL_DEST_PATH}/"; then
    log "Failed to copy backup to ${LOCAL_DEST_PATH}. Aborting."
    exit 1
  fi
  log "File copied: ${LOCAL_DEST_PATH}/$(basename "$FILE")"
}

for bfile in "${backup_files[@]}"; do
  case "${DESTINATION}" in
    telegram)
      send_to_telegram "$bfile"
      ;;
    local)
      copy_to_local "$bfile"
      ;;
    both)
      send_to_telegram "$bfile"
      copy_to_local "$bfile"
      ;;
    *)
      log "Unknown destination '${DESTINATION}'. Defaulting to Telegram."
      send_to_telegram "$bfile"
      ;;
  esac
done

log "All backup parts delivered successfully."
date +%s > "$LAST_RUN_FILE"

# Final cleanup
shopt -s nullglob
for old in /root/*_"${REMARK}${TAG}"*; do
  rm -f -- "$old" 2>/dev/null || true
done
shopt -u nullglob
EOL

  # Replace placeholders in generated script
  sed -i \
    -e "s|__REMARK__|$(sed_escape "${REMARK}")|g" \
    -e "s|__PROJECT_NAME__|$(sed_escape "${PROJECT_NAME}")|g" \
    -e "s|__VERSION__|$(sed_escape "${VERSION}")|g" \
    -e "s|__TAG__|$(sed_escape "${TAG}")|g" \
    -e "s|__BACKUP_SUFFIX__|$(sed_escape "${BACKUP_SUFFIX}")|g" \
    -e "s|__SPLIT_SIZE__|$(sed_escape "${SPLIT_SIZE}")|g" \
    -e "s|__XUI_DB_DIR__|$(sed_escape "${XUI_DB_FOLDER_GLOBAL}")|g" \
    -e "s|__TIMEZONE__|$(sed_escape "${TIMEZONE}")|g" \
    -e "s|__TG_BOT__|$(sed_escape "${TELEGRAM_BOT_TOKEN}")|g" \
    -e "s|__TG_CHAT__|$(sed_escape "${TELEGRAM_CHAT_ID}")|g" \
    -e "s|__TG_TOPIC__|$(sed_escape "${TELEGRAM_TOPIC_ID}")|g" \
    -e "s|__TG_PROXY__|$(sed_escape "${TELEGRAM_PROXY:-}")|g" \
    -e "s|__DESTINATION__|$(sed_escape "${DESTINATION}")|g" \
    -e "s|__LOCAL_DEST_PATH__|$(sed_escape "${LOCAL_DEST_PATH}")|g" \
    -e "s|__ENCRYPT_ENABLED__|$(sed_escape "${ENCRYPT_ENABLED}")|g" \
    -e "s|__ENCRYPT_TOOL__|$(sed_escape "${ENCRYPT_TOOL}")|g" \
    -e "s|__ENCRYPT_PASSWORD__|$(sed_escape "${ENCRYPT_PASSWORD}")|g" \
    -e "s|__INTERVAL_MINUTES__|$(sed_escape "${INTERVAL_MINUTES}")|g" \
    "$BACKUP_PATH"

  # 700: owner-only read/write/execute. Keeps the embedded Telegram token and
  # encryption password unreadable to other local users, while still leaving
  # the script executable so cron can invoke it directly by path. (600 alone
  # would silently break cron: it can run "bash script.sh" in the foreground,
  # but crontab entries execute the path directly and need the +x bit.)
  chmod 700 "$BACKUP_PATH"
  success "Backup script created: $BACKUP_PATH (permissions locked to 700 — owner-only, still executable)"

  if [[ -n "${TELEGRAM_PROXY:-}" ]]; then
    success "Telegram proxy: $(mask_proxy "$TELEGRAM_PROXY")"
  fi

  log "Running the backup script for the first time..."

  # Force first run to ensure an initial backup is created and sent immediately
  if FORCE_RUN=1 bash "$BACKUP_PATH"; then
    success "First backup created and sent successfully."
  else
    rc=$?
    if [ "$rc" -eq 75 ]; then
      warn "First run skipped: not due yet by interval gate. You can force a manual run with: FORCE_RUN=1 bash $BACKUP_PATH"
    else
      error "Failed to run backup script (exit $rc). Please check the server."
    fi
  fi

  log "Setting up cron job..."
  if (crontab -l 2>/dev/null | grep -vF "$BACKUP_PATH" || true; echo "$TIMER $BACKUP_PATH") | crontab -; then
    success "Cron job set up successfully. Backups will run automatically."
  else
    error "Failed to set up cron job. You can set it manually: $TIMER $BACKUP_PATH"
  fi

  success "🎉 ${PROJECT_NAME} is set up and running!"
  success "Backup script location: $BACKUP_PATH"
  success "Cron job: $TIMER"
  success "Owner: ${OWNER}"
  exit 0
}

#######################################
#            Silent / CLI mode        #
#######################################

usage() {
  cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Options:
  --help                     Show this help message
  --silent                   Run in silent (non-interactive) mode; must be
                             combined with an action flag
  --install                  Install a new backup profile (silent mode)
  --edit REMARK              Edit an existing profile by remark (silent mode)
  --remove                   Remove all NovaBackuper scripts and cron jobs
  --run                      Run all backup scripts immediately
  --update                   Update NovaBackuper to the latest version

Silent --install flags:
  --remark         NAME      Profile remark (letters/numbers/underscores, >=3 chars)
  --interval       MINUTES   Backup interval in minutes (1-1440)
  --timezone       TZ        IANA timezone (e.g. Asia/Tehran)
  --destination    DEST      telegram | local | both
  --local-path     PATH      Local destination path (required if destination=local/both)
  --telegram-token TOKEN     Telegram bot token
  --telegram-chat-id ID      Telegram chat ID
  --telegram-topic-id ID     Telegram topic/thread ID (optional)
  --telegram-proxy URL       SOCKS5 proxy used to reach Telegram (optional)
                             Format: socks5://USER:PASS@HOST:PORT
  --encrypt        yes|no    Enable encryption
  --password       PASS      Encryption password (required if --encrypt yes)

Silent --edit REMARK flags (all optional; only supplied fields are changed):
  --interval, --timezone, --destination, --local-path,
  --telegram-token, --telegram-chat-id, --telegram-topic-id,
  --telegram-proxy (use "none" to remove it), --encrypt, --password

Examples:
  $(basename "$0") --silent --install \\
      --remark main --interval 60 \\
      --telegram-token 123:ABC --telegram-chat-id -100123 \\
      --timezone Asia/Tehran \\
      --destination telegram \\
      --encrypt no

  $(basename "$0") --silent --edit main --interval 30
  $(basename "$0") --silent --edit main \\
      --telegram-proxy socks5://user:pass@host:2030
  $(basename "$0") --silent --remove
  $(basename "$0") --silent --run
EOF
}

# Validate a Telegram connection silently (no interactive prompt)
_silent_validate_telegram() {
  local token="$1" chat="$2" topic="${3:-}" proxy="${4:-}"
  telegram_test_message "$token" "$chat" "$topic" "$proxy"
}

# Validate an IANA timezone string
_validate_tz() {
  TZ="$1" date >/dev/null 2>&1
}

# Validate a local destination path
_validate_local_path() {
  [[ -d "$1" && -w "$1" ]]
}

silent_install() {
  # All required fields must already be in global vars set by parse_args
  local err=0

  # --- Remark ---
  if [[ -z "${REMARK:-}" ]]; then
    echo "[ERROR] --remark is required." >&2; err=1
  elif ! [[ "$REMARK" =~ ^[a-zA-Z0-9_]+$ ]] || [ ${#REMARK} -lt 3 ]; then
    echo "[ERROR] --remark must be alphanumeric/underscore and at least 3 chars." >&2; err=1
  elif [ -e "/root/_${REMARK}${SCRIPT_SUFFIX}" ]; then
    echo "[ERROR] Profile '${REMARK}' already exists." >&2; err=1
  fi

  # --- Interval ---
  if [[ -z "${INTERVAL_MINUTES:-}" ]]; then
    echo "[ERROR] --interval is required." >&2; err=1
  elif ! [[ "$INTERVAL_MINUTES" =~ ^[0-9]+$ ]] || [ "$INTERVAL_MINUTES" -lt 1 ] || [ "$INTERVAL_MINUTES" -gt 1440 ]; then
    echo "[ERROR] --interval must be a number between 1 and 1440." >&2; err=1
  fi

  # --- Timezone ---
  if [[ -z "${TIMEZONE:-}" ]]; then
    echo "[ERROR] --timezone is required." >&2; err=1
  elif ! _validate_tz "${TIMEZONE}"; then
    echo "[ERROR] Invalid timezone: ${TIMEZONE}" >&2; err=1
  fi

  # --- Destination ---
  case "${DESTINATION:-}" in
    telegram|local|both) ;;
    "") echo "[ERROR] --destination is required (telegram|local|both)." >&2; err=1 ;;
    *)  echo "[ERROR] Invalid destination '${DESTINATION}'. Use: telegram|local|both." >&2; err=1 ;;
  esac

  # --- Local path ---
  if [[ "${DESTINATION:-}" == "local" || "${DESTINATION:-}" == "both" ]]; then
    if [[ -z "${LOCAL_DEST_PATH:-}" ]]; then
      echo "[ERROR] --local-path is required when destination is local/both." >&2; err=1
    elif ! _validate_local_path "${LOCAL_DEST_PATH}"; then
      echo "[ERROR] Local path '${LOCAL_DEST_PATH}' does not exist or is not writable." >&2; err=1
    fi
  fi

  # --- Telegram ---
  if [[ "${DESTINATION:-}" == "telegram" || "${DESTINATION:-}" == "both" ]]; then
    if [[ -z "${TELEGRAM_BOT_TOKEN:-}" ]]; then
      echo "[ERROR] --telegram-token is required for Telegram destination." >&2; err=1
    elif [[ ! "$TELEGRAM_BOT_TOKEN" =~ ^[0-9]+:[a-zA-Z0-9_-]{35,}$ ]]; then
      echo "[ERROR] Invalid bot token format." >&2; err=1
    fi
    if [[ -z "${TELEGRAM_CHAT_ID:-}" ]]; then
      echo "[ERROR] --telegram-chat-id is required for Telegram destination." >&2; err=1
    elif [[ ! "$TELEGRAM_CHAT_ID" =~ ^-?[0-9]+$ ]]; then
      echo "[ERROR] Invalid chat ID format." >&2; err=1
    fi
    if [[ -n "${TELEGRAM_TOPIC_ID:-}" ]] && [[ ! "$TELEGRAM_TOPIC_ID" =~ ^[0-9]+$ ]]; then
      echo "[ERROR] Invalid topic ID format (must be a number)." >&2; err=1
    fi
  fi

  # --- Telegram proxy (only meaningful for Telegram delivery) ---
  if [[ -n "${TELEGRAM_PROXY:-}" ]]; then
    if [[ "${DESTINATION:-}" == "local" ]]; then
      echo "[WARN] --telegram-proxy ignored: destination is local only." >&2
      TELEGRAM_PROXY=""
    elif ! validate_socks5_proxy "$TELEGRAM_PROXY"; then
      echo "[ERROR] Invalid --telegram-proxy. Use: socks5://USER:PASS@HOST:PORT" >&2; err=1
    fi
  fi

  # --- Encryption ---
  case "${ENCRYPT_ENABLED:-no}" in
    yes|no) ;;
    *) echo "[ERROR] --encrypt must be yes or no." >&2; err=1 ;;
  esac

  if [[ "${ENCRYPT_ENABLED:-no}" == "yes" ]]; then
    if [[ -z "${ENCRYPT_PASSWORD:-}" ]]; then
      echo "[ERROR] --password is required when --encrypt yes." >&2; err=1
    fi
    ENCRYPT_TOOL=$(detect_encrypt_tool)
    if [[ -z "$ENCRYPT_TOOL" ]]; then
      echo "[ERROR] Encryption requested but neither 7z nor zip is available." >&2; err=1
    fi
  else
    ENCRYPT_TOOL=""
    ENCRYPT_PASSWORD=""
  fi

  [ "$err" -ne 0 ] && exit 1

  # --- Telegram validation (network) ---
  if [[ "${DESTINATION}" == "telegram" || "${DESTINATION}" == "both" ]]; then
    echo "[INFO] Validating Telegram credentials..."
    local tg_resp
    tg_resp=$(_silent_validate_telegram "${TELEGRAM_BOT_TOKEN}" "${TELEGRAM_CHAT_ID}" "${TELEGRAM_TOPIC_ID:-}" "${TELEGRAM_PROXY:-}")
    if [[ "$tg_resp" -ne 200 ]]; then
      echo "[ERROR] Telegram validation failed (HTTP $tg_resp). Check token/chat-id/topic-id/proxy." >&2
      exit 1
    fi
    echo "[INFO] Telegram credentials valid."
  fi

  # --- x-ui check ---
  local XUI_DB_FOLDER="/etc/x-ui"
  if [ ! -d "$XUI_DB_FOLDER" ] || [ ! -f "${XUI_DB_FOLDER}/x-ui.db" ]; then
    echo "[ERROR] x-ui not found at ${XUI_DB_FOLDER}." >&2; exit 1
  fi
  XUI_DB_FOLDER_GLOBAL="$XUI_DB_FOLDER"

  # --- Cron timer ---
  if [ "$INTERVAL_MINUTES" -lt 5 ]; then
    CRON_BASE_MINUTES=1
  else
    CRON_BASE_MINUTES=5
  fi
  TIMER="*/${CRON_BASE_MINUTES} * * * *"

  # --- Generate ---
  TELEGRAM_TOPIC_ID="${TELEGRAM_TOPIC_ID:-}"
  LOCAL_DEST_PATH="${LOCAL_DEST_PATH:-}"
  generate_script
}

silent_edit() {
  local edit_remark="${1:-}"
  if [[ -z "$edit_remark" ]]; then
    echo "[ERROR] --edit requires a REMARK argument." >&2; exit 1
  fi

  local script="/root/_${edit_remark}${SCRIPT_SUFFIX}"
  if [[ ! -f "$script" ]]; then
    echo "[ERROR] Profile '${edit_remark}' not found at ${script}." >&2; exit 1
  fi

  local changed=0

  # Interval
  if [[ -n "${INTERVAL_MINUTES:-}" ]]; then
    if ! [[ "$INTERVAL_MINUTES" =~ ^[0-9]+$ ]] || [ "$INTERVAL_MINUTES" -lt 1 ] || [ "$INTERVAL_MINUTES" -gt 1440 ]; then
      echo "[ERROR] --interval must be 1-1440." >&2; exit 1
    fi
    _set_script_value "$script" "INTERVAL_MINUTES" "$INTERVAL_MINUTES"
    local cron_base
    if [ "$INTERVAL_MINUTES" -lt 5 ]; then cron_base=1; else cron_base=5; fi
    local new_timer="*/${cron_base} * * * *"
    (crontab -l 2>/dev/null | grep -vF "$script" || true; echo "$new_timer $script") | crontab -
    echo "[INFO] Interval updated to ${INTERVAL_MINUTES} min."
    changed=1
  fi

  # Timezone
  if [[ -n "${TIMEZONE:-}" ]]; then
    if ! _validate_tz "$TIMEZONE"; then
      echo "[ERROR] Invalid timezone: ${TIMEZONE}" >&2; exit 1
    fi
    _set_script_value "$script" "TIMEZONE" "$TIMEZONE"
    echo "[INFO] Timezone updated to ${TIMEZONE}."
    changed=1
  fi

  # Destination
  if [[ -n "${DESTINATION:-}" ]]; then
    case "$DESTINATION" in
      telegram|local|both) ;;
      *) echo "[ERROR] Invalid destination '${DESTINATION}'." >&2; exit 1 ;;
    esac
    _set_script_value "$script" "DESTINATION" "$DESTINATION"
    echo "[INFO] Destination updated to ${DESTINATION}."
    changed=1
  fi

  # Local path
  if [[ -n "${LOCAL_DEST_PATH:-}" ]]; then
    if ! _validate_local_path "$LOCAL_DEST_PATH"; then
      echo "[ERROR] Local path '${LOCAL_DEST_PATH}' does not exist or is not writable." >&2; exit 1
    fi
    _set_script_value "$script" "LOCAL_DEST_PATH" "$LOCAL_DEST_PATH"
    echo "[INFO] Local path updated to ${LOCAL_DEST_PATH}."
    changed=1
  fi

  # Telegram token
  if [[ -n "${TELEGRAM_BOT_TOKEN:-}" ]]; then
    if [[ ! "$TELEGRAM_BOT_TOKEN" =~ ^[0-9]+:[a-zA-Z0-9_-]{35,}$ ]]; then
      echo "[ERROR] Invalid bot token format." >&2; exit 1
    fi
    _set_script_value "$script" "TELEGRAM_BOT_TOKEN" "$TELEGRAM_BOT_TOKEN"
    echo "[INFO] Telegram bot token updated."
    changed=1
  fi

  # Telegram chat ID
  if [[ -n "${TELEGRAM_CHAT_ID:-}" ]]; then
    if [[ ! "$TELEGRAM_CHAT_ID" =~ ^-?[0-9]+$ ]]; then
      echo "[ERROR] Invalid chat ID format." >&2; exit 1
    fi
    _set_script_value "$script" "TELEGRAM_CHAT_ID" "$TELEGRAM_CHAT_ID"
    echo "[INFO] Telegram chat ID updated."
    changed=1
  fi

  # Telegram topic ID
  if [[ -n "${TELEGRAM_TOPIC_ID:-}" ]]; then
    if [[ ! "$TELEGRAM_TOPIC_ID" =~ ^[0-9]+$ ]]; then
      echo "[ERROR] Invalid topic ID format (must be a number)." >&2; exit 1
    fi
    _set_script_value "$script" "TELEGRAM_TOPIC_ID" "$TELEGRAM_TOPIC_ID"
    echo "[INFO] Telegram topic ID updated."
    changed=1
  fi

  # Telegram proxy ("none" removes it)
  if [[ -n "${TELEGRAM_PROXY:-}" ]]; then
    if ! grep -q '^TELEGRAM_PROXY=' "$script"; then
      echo "[ERROR] Profile '${edit_remark}' was created by an older version without proxy support. Remove it and install again." >&2; exit 1
    fi
    if [[ "$TELEGRAM_PROXY" == "none" ]]; then
      _set_script_value "$script" "TELEGRAM_PROXY" ""
      echo "[INFO] Telegram proxy disabled."
    else
      if ! validate_socks5_proxy "$TELEGRAM_PROXY"; then
        echo "[ERROR] Invalid --telegram-proxy. Use: socks5://USER:PASS@HOST:PORT" >&2; exit 1
      fi
      _set_script_value "$script" "TELEGRAM_PROXY" "$TELEGRAM_PROXY"
      echo "[INFO] Telegram proxy updated."
    fi
    changed=1
  fi

  # Encryption (only when --encrypt was explicitly given; otherwise the
  # default "no" would silently disable encryption on every edit)
  if [[ "${ENCRYPT_SET:-0}" == "1" ]]; then
    case "$ENCRYPT_ENABLED" in
      yes|no) ;;
      *) echo "[ERROR] --encrypt must be yes or no." >&2; exit 1 ;;
    esac
    local enc_tool="" enc_pass=""
    if [[ "$ENCRYPT_ENABLED" == "yes" ]]; then
      enc_tool=$(detect_encrypt_tool)
      if [[ -z "$enc_tool" ]]; then
        echo "[ERROR] Neither 7z nor zip available for encryption." >&2; exit 1
      fi
      if [[ -z "${ENCRYPT_PASSWORD:-}" ]]; then
        echo "[ERROR] --password is required when --encrypt yes." >&2; exit 1
      fi
      enc_pass="${ENCRYPT_PASSWORD}"
    fi
    _set_script_value "$script" "ENCRYPT_ENABLED"  "$ENCRYPT_ENABLED"
    _set_script_value "$script" "ENCRYPT_TOOL"     "$enc_tool"
    _set_script_value "$script" "ENCRYPT_PASSWORD" "$enc_pass"
    echo "[INFO] Encryption settings updated."
    changed=1
  fi

  if [[ "$changed" -eq 0 ]]; then
    echo "[WARN] No changes specified. Use --help for available flags."
  else
    echo "[SUCCESS] Profile '${edit_remark}' updated."
  fi
}

parse_args() {
  # Defaults
  SILENT_MODE=0
  CLI_ACTION=""
  CLI_EDIT_REMARK=""
  ENCRYPT_SET=0
  REMARK="${REMARK:-}"
  INTERVAL_MINUTES="${INTERVAL_MINUTES:-}"
  TIMEZONE="${TIMEZONE:-}"
  DESTINATION="${DESTINATION:-}"
  LOCAL_DEST_PATH="${LOCAL_DEST_PATH:-}"
  TELEGRAM_BOT_TOKEN="${TELEGRAM_BOT_TOKEN:-}"
  TELEGRAM_CHAT_ID="${TELEGRAM_CHAT_ID:-}"
  TELEGRAM_TOPIC_ID="${TELEGRAM_TOPIC_ID:-}"
  TELEGRAM_PROXY="${TELEGRAM_PROXY:-}"
  ENCRYPT_ENABLED="${ENCRYPT_ENABLED:-no}"
  ENCRYPT_PASSWORD="${ENCRYPT_PASSWORD:-}"
  ENCRYPT_TOOL=""

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --help|-h)
        usage
        exit 0
        ;;
      --silent)
        SILENT_MODE=1
        shift
        ;;
      --install)
        CLI_ACTION="install"
        shift
        ;;
      --edit)
        CLI_ACTION="edit"
        CLI_EDIT_REMARK="${2:-}"
        shift; [[ $# -gt 0 ]] && shift || true
        ;;
      --remove)
        CLI_ACTION="remove"
        shift
        ;;
      --run)
        CLI_ACTION="run"
        shift
        ;;
      --update)
        CLI_ACTION="update"
        shift
        ;;
      --remark)
        REMARK="${2:-}"; shift 2
        ;;
      --interval)
        INTERVAL_MINUTES="${2:-}"; shift 2
        ;;
      --timezone)
        TIMEZONE="${2:-}"; shift 2
        ;;
      --destination)
        DESTINATION="${2:-}"; shift 2
        ;;
      --local-path)
        LOCAL_DEST_PATH="${2:-}"; shift 2
        ;;
      --telegram-token)
        TELEGRAM_BOT_TOKEN="${2:-}"; shift 2
        ;;
      --telegram-chat-id)
        TELEGRAM_CHAT_ID="${2:-}"; shift 2
        ;;
      --telegram-topic-id)
        TELEGRAM_TOPIC_ID="${2:-}"; shift 2
        ;;
      --telegram-proxy)
        TELEGRAM_PROXY="${2:-}"; shift 2
        ;;
      --encrypt)
        ENCRYPT_ENABLED="${2:-no}"; ENCRYPT_SET=1; shift 2
        ;;
      --password)
        ENCRYPT_PASSWORD="${2:-}"; shift 2
        ;;
      *)
        echo "[ERROR] Unknown argument: $1" >&2
        usage
        exit 1
        ;;
    esac
  done
}

run_cli() {
  check_root

  case "$CLI_ACTION" in
    install)
      install_dependencies
      silent_install
      ;;
    edit)
      silent_edit "$CLI_EDIT_REMARK"
      ;;
    remove)
      cleanup_backups
      ;;
    run)
      run_all_backup_scripts
      ;;
    update)
      update_novabackuper
      ;;
    "")
      echo "[ERROR] --silent requires an action: --install, --edit, --remove, --run, or --update." >&2
      usage
      exit 1
      ;;
    *)
      echo "[ERROR] Unknown action: ${CLI_ACTION}" >&2
      usage
      exit 1
      ;;
  esac
}

#######################################
#                 main                #
#######################################

main() {
  parse_args "$@"

  if [[ "$SILENT_MODE" -eq 1 || -n "$CLI_ACTION" ]]; then
    run_cli
  else
    clear
    echo ""
    echo -e "${C[c]}╔══════════════════════════════════════════════════╗${C[reset]}"
    echo -e "${C[c]}║${C[reset]}   ${C[w]}${PROJECT_NAME}${C[reset]} ${C[d]}${VERSION}${C[reset]}                                ${C[c]}║${C[reset]}"
    echo -e "${C[c]}║${C[reset]}   ${C[d]}by ${OWNER}${C[reset]}                              ${C[c]}║${C[reset]}"
    echo -e "${C[c]}╚══════════════════════════════════════════════════╝${C[reset]}"
    echo ""
    check_root
    menu
  fi
}

main "$@"