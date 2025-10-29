#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<EOF
Usage:
  $0 -L <users_file> [-p port] [-t timeout] [-o log_file] [-O output_file] <host>

Options:
  -L <file>    File with usernames (one per line)
  -p <port>    POP3 port (default: 110)
  -t <sec>     Read timeout in seconds (default: 5)
  -o <file>    Log file (default: stdout)
  -O <file>    Output file for valid users (default: valid_users.txt)

Example:
  $0 -L users.txt -p 110 -O mail.example.com
EOF
  exit 1
}

users_file=""
port=110
timeout_sec=5
log_file=""
output_file="valid_users.txt"

while getopts ":L:p:t:o:O:" opt; do
  case "$opt" in
    L) users_file="$OPTARG" ;;
    p) port="$OPTARG" ;;
    t) timeout_sec="$OPTARG" ;;
    o) log_file="$OPTARG" ;;
    O) output_file="$OPTARG" ;;
    *) usage ;;
  esac
done
shift $((OPTIND-1))

if [[ -z "$users_file" || $# -lt 1 ]]; then
  usage
fi
host="$1"

if [[ ! -f "$users_file" ]]; then
  echo "User file not found: $users_file" >&2
  exit 2
fi

: > "$output_file"

log() {
  local ts msg
  ts=$(date '+%Y-%m-%d %H:%M:%S')
  msg="[$ts] $*"
  if [[ -n "$log_file" ]]; then
    echo "$msg" >> "$log_file"
  else
    echo "$msg"
  fi
}

check_user() {
  local user="$1"
  resp_user=""
  exec 3<>/dev/tcp/"$host"/"$port" 2>/dev/null || return 10
  if ! IFS= read -r -t "$timeout_sec" banner <&3; then
    exec 3<&-; exec 3>&-
    return 11
  fi
  printf 'USER %s\r\n' "$user" >&3
  if ! IFS= read -r -t "$timeout_sec" resp_user <&3; then
    exec 3<&-; exec 3>&-
    return 12
  fi
  resp_user=$(echo "$resp_user" | tr -d '\r\n')
  exec 3<&-; exec 3>&-
  return 0
}

while IFS= read -r raw || [[ -n "$raw" ]]; do
  line="${raw%%$'\r'}"
  [[ -z "$line" ]] && continue
  [[ "${line:0:1}" == "#" ]] && continue
  user="$(echo "$line" | xargs)"
  [[ -z "$user" ]] && continue

  if check_user "$user"; then
    if [[ "$resp_user" =~ ^\+OK ]]; then
      log "EXISTS: user='$user' | response: $resp_user"
      echo "$user" >> "$output_file"
    else
      log "NOTFOUND: user='$user' | response: $resp_user"
    fi
  else
    code=$?
    log "ERROR: user='$user' | connection/timeout (code $code)"
  fi
done < "$users_file"

log "Scan complete. Valid users saved to: $output_file"
