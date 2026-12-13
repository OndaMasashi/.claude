#!/bin/bash
# block-secrets.sh と post-commit-simplify.sh が共有する、Bash のコマンド文字列から git の操作を見つける部品。
# 両フックが source する。片方だけ直して検出がずれるのを防ぐため 1 か所に置く。
#
# 以前は両フックとも「コマンドが git commit で始まるか」だけを見ていたため、
# cd ... && git add ... && git commit の形を素通りしていた
# （2026-07-22〜12-13 の実コミット 701 件中 452 件。improvement_list/2026-12-13_harness-check.md）。

# git の -C / -c の値。引用符つき（空白を含むパス）や、途中に引用符がある値（user.name="A B"）も受ける。
# 全体を 1 つの組（外側の括弧）として取り出せるようにしてある（内側の括弧の番号も 1 つ使う）
GIT_OPT_ARG='(("[^"]*"|'"'"'[^'"'"']*'"'"'|[^[:space:]"'"'"';&|])+)'

# コマンドの位置: 行頭、; & | ( ` { ! の直後、$( の直後、then / do / else / elif / if / while / until の後。
# その後ろに、コマンドの前に付く語（VAR=値、env / sudo / command / exec / nohup / time、timeout <秒>）が並んでもよい。
# 引用符の直後は入れない（echo "git commit" を拾わないため）。block-rm.sh にも同じ考え方の定義がある（あちらは引用符も含む）
# （VAR=値は引用符で囲んだ "VAR=値" も受ける）
CMD_POS_RE='(^|[;&|(`{!]|\$\(|(^|[[:space:]])(then|do|else|elif|if|while|until)[[:space:]])([[:space:]]*((env|sudo|command|exec|nohup|time)[[:space:]]+|timeout[[:space:]]+[^[:space:]]+[[:space:]]+|["'"'"']?[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+))*[[:space:]]*'

# git とサブコマンドの間の全体の指定（-C <dir>、-c <key=value>、--no-pager、--git-dir=<path>、--git-dir <path> など）
# （-P（--no-pager）のような 1 文字の指定と、引用符で囲んだ指定 "--git-dir=..." も）
GIT_GLOBAL_OPTS_RE='([[:space:]]+(-[Cc][[:space:]]+'"$GIT_OPT_ARG"'|--(git-dir|work-tree|namespace)[[:space:]]+'"$GIT_OPT_ARG"'|--[a-z-]+(=[^[:space:];&|]+)?|-[A-Za-z]|"[^"]*"|'"'"'[^'"'"']*'"'"'))*'

# $1 のコマンド文字列に、コマンドの位置にある git $2 が含まれるか。
# echo 'git commit' のような引用符の中の文字列は拾わない。git commit-tree も拾わない。
# 両フックとも Bash の呼び出しのたびに動くので、grep を起動せず bash の正規表現で見る
# （Windows では grep の起動 1 回に約 0.05〜0.15 秒かかる）。
# grep と同じく 1 行ずつ判定するため、for の語分けを改行だけにして行に分ける。空の行は飛ぶが、空の行は一致しない。
# while read と <<< で分けると、長い heredoc（2000 行）で grep の 4 倍遅くなるので使わない
has_git_subcommand() {
  local - line re IFS=$'\n'   # local - で、下の set -f を関数の中だけにする
  set -f                       # 行の中の * などをファイル名に展開しない
  # サブコマンドの直後は空白・行末のほか、; & | ) < > でもよい（git push; echo ok、(cd x && git push)、git push>/dev/null）
  re="${CMD_POS_RE}git${GIT_GLOBAL_OPTS_RE}"'[[:space:]]+'"$2"'([[:space:];&|)<>]|$)'
  for line in $1; do
    [[ $line =~ $re ]] && return 0
  done
  return 1
}

# && || ; | で区切った 1 つのコマンド $1 から、先頭の ( { ! と then / do / if などの語、
# VAR=値・env・sudo・command・exec・nohup・time・timeout <秒> を外して、結果を STRIPPED に入れる。
# block-secrets.sh が「この断片は cd か git か」を見る前に使う（has_git_subcommand と同じ範囲を受けるため）。
# 呼ぶたびにプロセスを複製しないよう、$( ) で受けずに変数へ入れる
strip_cmd_prefix() {
  local s=$1 word_re='^(then|do|else|elif|if|while|until|env|sudo|command|exec|nohup|time)([[:space:]]+|$)'
  local timeout_re='^timeout[[:space:]]+[^[:space:]]+([[:space:]]+|$)' assign_re='^["'"'"']?[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*([[:space:]]+|$)'
  while :; do
    s=${s#"${s%%[![:space:]({!]*}"}   # 先頭の空白と ( { !
    [[ $s =~ $word_re || $s =~ $timeout_re || $s =~ $assign_re ]] || break
    s=${s:${#BASH_REMATCH[0]}}
  done
  STRIPPED=$s
}
