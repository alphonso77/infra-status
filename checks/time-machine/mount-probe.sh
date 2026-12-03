# Runs on the host: is /Volumes/$TM_VOLUME mounted? mount's
# "<dev> on <path> (<options>)" keeps a path with spaces whole; df's columns don't.
if mount | grep -qF " on /Volumes/$TM_VOLUME ("; then echo mounted=true; else echo mounted=false; fi
