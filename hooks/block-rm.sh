#!/bin/bash
# 再帰的な強制削除（rm -rf とその書き換え）を止める PreToolUse フック。
#
# 2026-12-13 変更: 以前は文字列 "rm -rf" だけを探していたため、rm -fr / rm -r -f / rm -Rf /
# rm --recursive --force を通していた。いまは「コマンドの位置にある rm」の引数を見て、
# 再帰（-r -R --recursive）と強制（-f --force）が両方そろったら止める。再帰だけの rm -r は以前と同じく通す。
# 以前の「文字列 rm -rf がどこかにあれば止める」判定も最後の受け皿として残す（位置の判定が追えない書き方
# 〜 まだ知らない前置きの後の rm など 〜 で、以前より止まらなくなることを防ぐ。echo 'rm -rf' も以前どおり止まる）。
# 中間ファイルの削除は find ... -delete を使う。
# jq は Windows 版で、-b が無いと改行が CRLF になる。行末に CR が残ると、行の最後の語の --force / --recursive を見落とす
COMMAND=$(jq -rb '.tool_input.command // ""')
# 行の継ぎ（行末の \ と改行）は 1 行につなぐ（rm -r \<改行> -f x）
COMMAND=${COMMAND//$'\\\n'/ }

# rm の手前（コマンドの位置）:
#  - 行頭、; & | ( ` { ! " ' の直後、$( の直後、then / do / else / elif / if / while / until の後
#    （bash -c "rm -rf x" を止めるため引用符の直後も含める）
#  - その後ろに VAR=値、前置きのコマンド（env / sudo / command / exec / nohup / time / eval / nice / ionice /
#    stdbuf / busybox / parallel / xargs。パス付き /usr/bin/env も、-u a や -n 1 のように値を取る指定も）、
#    timeout <秒> が並んでもよい
#  - find の -exec / -execdir / -ok / -okdir の後
# rm 本体は \rm、パス付き（/bin/rm、C:/.../rm）、rm.exe、引用符で囲んだ "rm" も含める。
# git-command-common.sh の CMD_POS_RE も同じ考え方（あちらは引用符と前置きのコマンドの一部を含まない）
Q='"'"'"
SEP_RE='(^|[;&|(`{!'"$Q"']|\$\(|(^|[[:space:]])(then|do|else|elif|if|while|until)[[:space:]])'
OPTS_RE='([[:space:]]+-[^[:space:]]+([[:space:]]+[^-[:space:]][^[:space:]]*)?)*'
WRAP_RE='(([^[:space:];&|]*/)?(env|sudo|command|exec|nohup|time|eval|nice|ionice|stdbuf|busybox|parallel|xargs)'"$OPTS_RE"'[[:space:]]+|timeout'"$OPTS_RE"'[[:space:]]+[^[:space:]]+[[:space:]]+|[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)'
RM_HEAD_RE='('"$SEP_RE"'([[:space:]]*'"$WRAP_RE"')*|-(exec|execdir|ok|okdir)[[:space:]]+)[[:space:]]*['"$Q"']?(\\|[^[:space:]'"$Q"';&|]*/)?rm(\.exe)?['"$Q"']?'

deny() {
  jq -n '{
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      permissionDecision: "deny",
      permissionDecisionReason: "rm -rf (recursive + force delete) is blocked by hook (~/.claude/hooks/block-rm.sh). Use find <dir> -delete for scratch files."
    }
  }' | tr -d '\r'   # jq は Windows 版で、改行が CRLF になる
  exit 0
}

# 引数の語を展開せずに数えるため、パス名展開を止める
set -f
while IFS= read -r line; do
  # 1 行に rm が複数あれば、行の前から順に切り出して見る
  while [[ $line =~ $RM_HEAD_RE ]]; do
    line=${line#*"${BASH_REMATCH[0]}"}
    # 次の区切りまでを引数とする。rm の直後が空白でも区切りでもなければ語の続き（rmdir など）なので飛ばす
    args=${line%%[;&|)\`]*}
    [[ -z $args || $args == [[:space:]]* ]] || continue
    recursive=0 force=0
    for w in $args; do
      w=${w//[\"\'\\]/}   # 引用符とバックスラッシュで書いた指定も同じに扱う（rm "-rf"、rm \-rf）
      case $w in
        --) break ;;
        # GNU rm は長い指定を紛れない範囲で省略して受ける（--rec、--forc）
        --*)
          [[ recursive == "${w#--}"* ]] && recursive=1
          [[ force == "${w#--}"* ]] && force=1
          ;;
        -*) [[ $w == *[rR]* ]] && recursive=1; [[ $w == *f* ]] && force=1 ;;
      esac
    done
    ((recursive && force)) && deny
  done
done <<< "$COMMAND"

# 最後の受け皿: 以前と同じく、文字列 rm -rf がどこかにあれば止める
[[ $COMMAND == *"rm -rf"* ]] && deny
exit 0
