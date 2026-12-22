#!/bin/bash
# Marca/desmarca sessões do Claude Code que estão esperando você.
# Chamado pelos hooks de ~/.claude/settings.json; lido pelo Café (Sources/Clawd.swift).
# Nunca falha a sessão: sai sempre 0. Precisa do jq (brew install jq).
set -u
JQ=$(command -v jq || echo /opt/homebrew/bin/jq)
DIR="$HOME/.claude/state/esperando"
SESS="$HOME/Library/Application Support/Claude/claude-code-sessions"
mkdir -p "$DIR" 2>/dev/null || exit 0

in=$(cat)
IFS=$'\x1f' read -r ev sid agent tool ntype < <(printf '%s' "$in" | "$JQ" -r '[
  .hook_event_name // "-", .session_id // "-", .agent_id // "-",
  .tool_name // "-", .notification_type // "-" ] | map(tostring) | join("\u001f")' 2>/dev/null) || exit 0
[ "$sid" = "-" ] && exit 0
f="$DIR/$sid.json"

marcar() { # $1 = tipo, $2 = detalhe
  local titulo=""
  local meta
  meta=$(grep -rl --include='local_*.json' "\"cliSessionId\":\"$sid\"" "$SESS" 2>/dev/null | head -1)
  [ -n "$meta" ] && titulo=$("$JQ" -r '.title // ""' "$meta" 2>/dev/null)
  printf '%s' "$in" | "$JQ" -c --arg tipo "$1" --arg det "$2" --arg titulo "$titulo" \
    --arg meta "$meta" --argjson ts "$(date +%s)" '{
      tipo: $tipo, detalhe: $det, titulo: $titulo, meta: $meta, ts: $ts,
      cwd: (.cwd // ""), session_id: .session_id }' > "$f.tmp" 2>/dev/null \
    && mv "$f.tmp" "$f"
}

limpar() {
  [ -f "$f" ] || return 0
  # Ferramenta de subagente só apaga espera de permissão (o subagente seguiu).
  if [ "$agent" != "-" ] && [ "$("$JQ" -r .tipo "$f" 2>/dev/null)" != "permissao" ]; then
    return 0
  fi
  rm -f "$f"
}

case "$ev" in
  Stop)              marcar terminou "fim do turno" ;;
  StopFailure)       marcar erro "turno parou com erro" ;;
  PermissionRequest) marcar permissao "$tool" ;;
  PreToolUse)
    if [ "$tool" = "AskUserQuestion" ]; then marcar pergunta "pergunta com opções"
    else limpar; fi ;;
  Notification)
    case "$ntype" in
      permission_prompt) [ -f "$f" ] || marcar permissao "permissão" ;;
      elicitation_dialog|elicitation_url_dialog|agent_needs_input) marcar pergunta "$ntype" ;;
    esac ;;
  UserPromptSubmit|PostToolUse|PostToolUseFailure) limpar ;;
  SessionEnd) rm -f "$f" ;;
esac
exit 0
