#!/usr/bin/env bash
set -euo pipefail

# 炁塔 · QiTower 零残留回滚卸载脚本
# 1. 安全解封所有曾被定身 (SIGSTOP) 的进程
# 2. 还原 ~/.claude/settings.json (.bak 备份或精准移除 _managed_by=qitower)
# 3. 退出 QiTower 并清理 App、CLI 软链与 ~/.qitower 运行态目录

INSTALL_APP="/Applications/QiTower.app"
LOCAL_HOOK="${HOME}/.local/bin/qitower-hook"
USR_HOOK="/usr/local/bin/qitower-hook"
RUNTIME_DIR="${HOME}/.qitower"
KEEP_STATE=0

for arg in "$@"; do
  case "$arg" in
    --keep-state) KEEP_STATE=1 ;;
    -h|--help)
      cat <<'EOF'
用法: ./scripts/uninstall.sh [选项]

选项:
  --keep-state  保留 ~/.qitower/state.json 历史记档，仅卸载程序与 Hook
  -h, --help    显示帮助
EOF
      exit 0
      ;;
    *)
      echo "未知参数: $arg" >&2
      exit 2
      ;;
  esac
done

echo "[1/4] 正在回滚 Claude Code Hooks 并解封定身进程..."
HOOK_EXEC=""
for candidate in \
  "${INSTALL_APP}/Contents/MacOS/qitower-hook" \
  "${LOCAL_HOOK}" \
  "${USR_HOOK}"
do
  if [[ -x "${candidate}" ]]; then
    HOOK_EXEC="${candidate}"
    break
  fi
done

if [[ -n "${HOOK_EXEC}" ]]; then
  "${HOOK_EXEC}" uninstall --restore || true
else
  echo "      未找到 qitower-hook，跳过 CLI 回滚步骤（如存在 ~/.claude/settings.json.qitower.bak 可手动恢复）。"
fi

echo "[2/4] 正在安全退出 QiTower..."
if pgrep -x QiTower >/dev/null 2>&1; then
  pkill -TERM -x QiTower || true
  sleep 1
  if pgrep -x QiTower >/dev/null 2>&1; then
    pkill -KILL -x QiTower || true
  fi
fi

echo "[3/4] 正在移除 QiTower.app 与 CLI 软链接..."
rm -rf "${INSTALL_APP}"
rm -f "${LOCAL_HOOK}"
if [[ -L "${USR_HOOK}" || -f "${USR_HOOK}" ]]; then
  rm -f "${USR_HOOK}" 2>/dev/null || echo "      提示: 无权限删除 ${USR_HOOK}，如需清理请手动 sudo rm -f ${USR_HOOK}"
fi

echo "[4/4] 正在清理本地运行态套接字与缓存..."
rm -f "${RUNTIME_DIR}/qitower.sock"
if [[ "${KEEP_STATE}" -eq 0 ]]; then
  rm -rf "${RUNTIME_DIR}"
fi

echo "QiTower 零残留卸载完成。"
