#!/usr/bin/env bash
# Installer for df-deploy. Creates a symlink at ~/.local/bin/df-deploy
# (and /usr/local/bin/df-deploy if writable) and prepares
# ~/.deletefix/ scaffolding so the tool is ready to use.
#
# Idempotent: safe to re-run after updates.

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$HERE/df-deploy"
[[ -x "$SRC" ]] || chmod +x "$SRC"

# Target order: user-local first (no sudo), then system if writable.
PRIMARY="$HOME/.local/bin"
mkdir -p "$PRIMARY"
ln -sf "$SRC" "$PRIMARY/df-deploy"
echo "✓ installed: $PRIMARY/df-deploy → $SRC"
MCP_SRC="$HERE/deletefix_model_mcp.py"
if [[ -f "$MCP_SRC" ]]; then
  chmod +x "$MCP_SRC"
  ln -sf "$MCP_SRC" "$PRIMARY/deletefix-model-mcp"
  echo "✓ installed: $PRIMARY/deletefix-model-mcp → $MCP_SRC"
fi

if [[ -w /usr/local/bin ]] && [[ ! -e /usr/local/bin/df-deploy ]]; then
  ln -sf "$SRC" /usr/local/bin/df-deploy
  echo "✓ installed: /usr/local/bin/df-deploy → $SRC"
fi

# Scaffold ~/.deletefix
DF_HOME="$HOME/.deletefix"
mkdir -p "$DF_HOME/scripts" "$DF_HOME/logs"
if [[ ! -f "$DF_HOME/projects.json" ]]; then
  echo '{"version":1,"projects":{}}' > "$DF_HOME/projects.json"
  echo "✓ created: $DF_HOME/projects.json"
fi

# Verify PATH
case ":$PATH:" in
  *":$PRIMARY:"*) ;;
  *)
    cat <<MSG

⚠ $PRIMARY 가 \$PATH 에 없어요. 다음 줄을 ~/.zshrc 에 추가하세요:

  export PATH="\$HOME/.local/bin:\$PATH"

그 다음 새 Terminal 창을 열거나 \`source ~/.zshrc\` 를 실행하세요.
MSG
    ;;
esac

echo ""
echo "▶ 첫 사용 예시:"
echo "  df-deploy doctor                                   # 진단"
echo "  df-deploy add /path/to/flutter/project                 # 프로젝트 등록"
echo "  df-deploy ls                                       # 등록된 목록"
echo "  df-deploy isle                                     # 배포"
