# Runs on the host: ask Ollama at $OLLAMA_URL (from the host itself) for its
# models and what's loaded. Prints key=value lines: curl's exit code, then each
# answer as base64 on one line, so the host needs only bash, curl and base64.
t=$(curl -sf --max-time 5 "$OLLAMA_URL/api/tags"); rc=$?
echo "rc=$rc"
if [ $rc = 0 ]; then
  printf 'tags='; printf '%s' "$t" | base64 | tr -d '\n'; echo
  printf 'ps='; curl -sf --max-time 5 "$OLLAMA_URL/api/ps" | base64 | tr -d '\n'; echo
fi
