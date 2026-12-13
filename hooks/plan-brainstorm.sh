#!/bin/bash
# PreToolUse hook for EnterPlanMode: 計画モードの手順（~/.claude/plan-mode-guide.md）を Claude に渡す
#
# 出力方式: PreToolUse で Claude に届く正規の経路は hookSpecificOutput.additionalContext（プレーンな echo は届かない）。
# 手順の本文は CLAUDE.md に常時載せず、計画モードに入ったときだけ渡す（公式の推奨: 一部の作業でしか使わない手順は
# 常時の文脈から外す）。permissionDecision は出さない（許可の判断は通常どおり）。
# 参照: https://code.claude.com/docs/en/hooks （additionalContext は 10,000 字まで。本文は約 2,000 字）
# CRLF 対策: Windows の jq.exe は stdout を CRLF で出すため tr -d '\r' で LF に正規化する。
cat > /dev/null
GUIDE="$HOME/.claude/plan-mode-guide.md"
if [ -f "$GUIDE" ]; then
  # jq は Windows 版なので、読むファイルのパスは C:/ の形で渡す
  jq -nc --rawfile ctx "$(cygpath -m "$GUIDE")" \
    '{hookSpecificOutput: {hookEventName: "PreToolUse", additionalContext: $ctx}}' | tr -d '\r'
else
  # 手順のファイルが無いときも、最低限の手順だけは渡す
  jq -nc --arg ctx "CLAUDE.md の計画の手順（目的確認→アプローチ比較→段階的質問→YAGNI）に従ってください。~/.claude/plan-mode-guide.md が見つかりません。" \
    '{hookSpecificOutput: {hookEventName: "PreToolUse", additionalContext: $ctx}}' | tr -d '\r'
fi
exit 0
