# retirement.sh -- sourced by session-start.sh and tars.sh. Builtins only,
# except one `date` when a date is set. Sets RET_STATE to off, soon or gone,
# plus RET_DATE and RET_URL. Anything unreadable or malformed means off.
# $1: the hooks folder. Portable to bash 3.2.
retirement_state() {
  local line="" today="" re_d='^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$'
  local re_u='^https://[A-Za-z0-9./_-]{1,100}$'
  RET_STATE=off RET_DATE="" RET_URL=""
  [ -f "$1/retirement.conf" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    line=${line%$'\r'}
    case $line in
      retire_on=*) RET_DATE=${line#retire_on=} ;;
      move_to=*) RET_URL=${line#move_to=} ;;
    esac
  done < "$1/retirement.conf"
  [[ $RET_DATE =~ $re_d ]] || return 0
  [[ $RET_URL =~ $re_u ]] || RET_URL="https://meetnolan.ai"
  today=$(date +%Y-%m-%d)
  [[ $today =~ $re_d ]] || return 0
  if [[ $today < $RET_DATE ]]; then RET_STATE=soon; else RET_STATE=gone; fi
}
