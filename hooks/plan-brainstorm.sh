#!/bin/bash
# PreToolUse hook for EnterPlanMode: ブレスト・フェーズのリマインド
#
# 出力方式 (2026-12-13 変更): 以前はプレーンな echo で出していたが、公式文書では PreToolUse の
# exit 0 のプレーン stdout は Claude に届くイベントに入っていない（届くのは UserPromptSubmit /
# UserPromptExpansion / SessionStart / PostModelSwitch）。PreToolUse で Claude に届く正規の経路は
# hookSpecificOutput.additionalContext なので JSON で出す。permissionDecision は出さない（許可の判断は通常どおり）。
# 参照: https://code.claude.com/docs/en/hooks
# CRLF 対策: Windows の jq.exe は stdout を CRLF で出すため tr -d '\r' で LF に正規化する。
cat > /dev/null
MSG="[Auto-Trigger] CLAUDE.md のブレスト・フェーズ（目的確認→アプローチ比較→段階的質問→YAGNI）に従ってください。単純作業・ユーザー指示があればスキップ可。
[Auto-Trigger] 並列化・自動化手段を検討する規模の計画なら ~/.claude/orchestration-guide.md を Read（サブエージェント/Agent Teams/動的ワークフロー(ultracode)/ワークツリー/batch/Agent SDK/CCR の適用条件・選択軸）。新規プロダクト起案・未経験領域なら CLAUDE.md「最上流の3点」「定石調査」も適用。"
jq -nc --arg ctx "$MSG" \
  '{hookSpecificOutput: {hookEventName: "PreToolUse", additionalContext: $ctx}}' | tr -d '\r'
exit 0
