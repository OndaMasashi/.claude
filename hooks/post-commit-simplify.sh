#!/bin/bash
# PostToolUse hook for Bash: git commit 検出時に /refine + improvement_list 記録を誘導する。
#
# 出力方式の理由 (2026-07-22 変更):
#   旧実装のプレーン echo (exit0) は PostToolUse ではモデルのコンテキストに届かない
#   （公式仕様では debug ログ止まり。exit0 stdout がコンテキストへ入るのは
#    UserPromptSubmit / UserPromptExpansion / SessionStart のみ）。
#   PostToolUse で確実に届く正規ルートは hookSpecificOutput.additionalContext (exit0+JSON)。
#   参照: https://code.claude.com/docs/en/hooks
#
# 検出の理由 (2026-12-13 変更):
#   以前は「コマンドが git commit で始まるか」だけを見ていて、実コミットの 64% を占める
#   cd ... && git add ... && git commit の形で誘導が出ていなかった。検出は git-command-common.sh に共通化した。
#
# CRLF 対策: Windows の jq.exe は stdout を CRLF で出すため tr -d '\r' で LF に正規化する
# （\r 混入は Claude Code 側の JSON パースを壊しうる）。
# Bash の呼び出しのたびに動くので、外部コマンドは jq の 1 回だけにする（-b で改行を LF のまま読む）
COMMAND=$(jq -rb '.tool_input.command // ""')

# 共通部品が読めなければ何もしない（誘導が出ないだけで、コマンドは止めない）。
# 共通部品はこのフックと同じフォルダにある（dirname と同じ結果を、外部コマンドを起動せずに得る）
case $0 in */*) HOOK_DIR=${0%/*} ;; *) HOOK_DIR=. ;; esac
. "$HOOK_DIR/git-command-common.sh" 2>/dev/null || exit 0

if has_git_subcommand "$COMMAND" commit; then
  MSG="コミットが完了しました。変更したコードについて、完了報告の前に (1) /refine（品質改善→正確性バグ検出）を実行し、(2) プロジェクトの improvement_list/ に改修履歴（対象ファイル・変更内容・理由）を1プラン=1ファイルで記録してください。軽微な変更（誤字・整形のみ）の場合は対象外です。"
  jq -nc --arg ctx "$MSG" \
    '{hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: $ctx}}' | tr -d '\r'
fi

exit 0
