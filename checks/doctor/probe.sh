# Runs on the host: runs $DOCTOR_COMMAND (a leading ~ means the home folder)
# and prints its output, then a last line "@@exit=<status>". Its stderr is dropped.
eval "$DOCTOR_COMMAND" 2>/dev/null
printf '\n@@exit=%s\n' $?
