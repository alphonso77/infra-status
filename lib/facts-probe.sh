# Runs on a host (macOS or Linux) and prints key=value facts every section with
# a host shows: its clock, when it booted, and on macOS who is at the console
# ("root" means the login window). Read-only.
echo "now=$(date +%s)"
os=$(uname -s)
echo "os=$os"
case $os in
  Darwin)
    echo "boot=$(sysctl -n kern.boottime | sed -E 's/^.*[{] sec = ([0-9]+),.*/\1/')"
    echo "console_user=$(stat -f %Su /dev/console 2>/dev/null)" ;;
  *)
    echo "boot=$(awk '/^btime/ {print $2}' /proc/stat 2>/dev/null)" ;;
esac
exit 0
