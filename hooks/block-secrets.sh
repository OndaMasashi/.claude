#!/bin/bash
# Block secrets in WRITE surfaces (S13-1 / S13-3):
#   1. Bash tool with literal secret patterns in command (S13-3 secret scan)
#   2. git commit: .env/config.yaml files and secret patterns in what is about to be committed (S13-1)
#   3. git push: .env/config.yaml files in the commits about to be pushed
#
# 2026-12-13 変更（improvement_list/2026-12-13_fix-hook-gaps.md）:
#   - git commit / git push をコマンドの途中（cd ... && git add ... && git commit など）でも見つける。
#     以前は行頭の git commit / git push だけを見ていて、実コミットの 64% を素通りしていた。
#     検出の正規表現は git-command-common.sh で post-commit-simplify.sh と共有する。
#   - 検査する場所を、cd の行き先と git -C の指定から求める（以前はセッションの作業フォルダだけを見ていた）。
#   - 同じコマンドの git add で加わるファイルも検査する。PreToolUse の時点ではまだ add されていないので、
#     本物の index の写し（GIT_INDEX_FILE）に同じ git add をかけて、コミットされる中身を再現する。
#     本物の index は変えない。add が作る blob（ファイルの中身）も一時フォルダに書かせ、本物の .git/objects を汚さない。
#   - cd 先のリポジトリで git を動かすので、そのリポジトリの設定に書かれたコマンドが許可の判断より前に走らないよう
#     core.fsmonitor を切り、diff は外部ツールと textconv を使わない（git add のフィルタは切れない。実際のコミットでも同じものが走る）。
#     ネットワークの共有フォルダ（//host/share）では git を動かさない。
#   - 同じコマンドの git init で作るリポジトリの最初のコミット（git init && git add -A && git commit）は、
#     一時フォルダの git で同じフォルダを作業ツリーとして再現する。git commit <path> / -i / -o のファイルも入れる。
#   - push は行き先のリモートと送るブランチを引数から読み、そのリモートにまだ無いコミットを見る
#     （別のリモート・別のブランチ・--all。追加したばかりの公開ミラーなら履歴すべて）。
#   - 止めるときの出力を、非推奨のトップレベル decision:block から hookSpecificOutput.permissionDecision へ移した。
#     理由の文に秘密の値そのものを載せない（以前は一致した行をそのまま理由に入れていた）。
#
# Hook script intentionally contains NO project-specific secret literals.
# Project-specific legacy secrets are matched via LEGACY_SECRET_HASHES env var
# (space-separated SHA256 hex values; user populates after rotation).
#
# READ tool intentionally NOT blocked — Claude must be able to inspect
# .env.example, ~/.claude/config.json etc. for debugging. Secrets are stopped
# at the write layer (this hook) and at log-write layer (log-bash.sh).

# cwd とコマンドを 1 回の jq で取り出す（このフックは Bash の呼び出しのたびに動き、jq の起動は 1 回約 0.1〜0.2 秒かかる）。
# Windows のパスにはタブが入らないので、cwd の後ろをタブで区切る。jq は Windows 版で、-b が無いと改行が CRLF になる
FIELDS=$(jq -rb '"\(.cwd // "")\t\(.tool_input.command // "")"')
CWD=${FIELDS%%$'\t'*}
COMMAND=${FIELDS#*$'\t'}

SENSITIVE_PATTERN='(^|/)(\.(env|env\.[^.]+)|config\.yaml)$'
EXCLUDE_PATTERN='\.(example|sample|template)$'

# Universal secret patterns (public prefixes, no leak risk to embed here)
UNIVERSAL_SECRET='(sk-ant-api03-[A-Za-z0-9_-]{20,}|FX_[A-Z_]*(SECRET|KEY|PASSWORD)\s*=\s*[^ "$]+)'

deny() {
  jq -nc --arg r "$1" \
    '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $r}}' | tr -d '\r'
  exit 0
}

# Hash-based legacy secret detection (no plaintext embedded)
# LEGACY_SECRET_HASHES env var: space-separated SHA256 hex (64 char) values.
# Tokens of length 6-40 with password-like character class are extracted from content,
# hashed, and compared against the env-provided allowlist.
hash_match_found() {
  local content="$1"
  [ -z "$LEGACY_SECRET_HASHES" ] && return 1
  while IFS= read -r tok; do
    [ -z "$tok" ] && continue
    h=$(printf '%s' "$tok" | sha256sum 2>/dev/null | awk '{print $1}')
    for target in $LEGACY_SECRET_HASHES; do
      if [ "$h" = "$target" ]; then
        return 0
      fi
    done
  done < <(printf '%s' "$content" | grep -oE '[A-Za-z0-9#@!_-]{6,40}' | sort -u)
  return 1
}

# ----- Bash tool: scan command for literal secret patterns (S13-3) -----
if [ -n "$COMMAND" ]; then
  if grep -qE "$UNIVERSAL_SECRET" <<< "$COMMAND"; then
    deny "S13-3: Bash command contains literal secret pattern (Anthropic key or FX env-var assignment). Use env-var indirection or .env file reference instead."
  fi
  if hash_match_found "$COMMAND"; then
    deny "S13-3: Bash command contains a legacy secret (SHA256 hash match against LEGACY_SECRET_HASHES). Rotate the secret first and use a placeholder."
  fi
fi

# ----- git commit / git push が無ければここで終わる（ほとんどの Bash 呼び出しはここで抜ける）-----
# 共通部品が読めなければ以前の「行頭だけ」の判定にも戻れないので、何もしない。
# 共通部品はこのフックと同じフォルダにある（dirname と同じ結果を、外部コマンドを起動せずに得る）
case $0 in */*) HOOK_DIR=${0%/*} ;; *) HOOK_DIR=. ;; esac
. "$HOOK_DIR/git-command-common.sh" 2>/dev/null || exit 0
has_git_subcommand "$COMMAND" commit || has_git_subcommand "$COMMAND" push || exit 0

# 再現に使う一時フォルダには、未コミットのファイルの中身（.env など）の写しが入る。時間切れや中断で終わっても消す
CLEANUP_DIR=""
trap '[ -n "$CLEANUP_DIR" ] && rm -rf "$CLEANUP_DIR"' EXIT
trap 'exit 1' INT TERM

# cd / git -C の行き先を、直前のフォルダを基準に求める
resolve_dir() { # $1=基準のフォルダ $2=指定された文字列
  local p=$2
  case $p in
    \"*\" | \'*\') p=${p:1:${#p}-2} ;;  # 引用符を外す
  esac
  case $p in
    "" | -) p=$1 ;;                     # cd - は追わない
    "~") p=$HOME ;;
    "~/"*) p=$HOME/${p#\~/} ;;
    /* | [A-Za-z]:[/\\]*) ;;            # 絶対パス（/c/... と C:/... と C:\...）
    *) p=$1/$p ;;
  esac
  # 途中の /./ と、末尾の /. と / を落とす（git init . と cd 先、git init newproj/ と cd newproj を同じフォルダとして比べるため）
  while [[ $p == */./* ]]; do p=${p//\/.\//\/}; done
  while :; do
    case $p in
      */.) p=${p%/.} ;;
      ?*/) p=${p%/} ;;
      *) break ;;
    esac
  done
  printf '%s' "$p"
}

# //host/share や \\host\share（ネットワークの共有フォルダ）か。そこで git を動かすと、許可の判断より前に
# Windows が相手のサーバーへ接続して自動でログインを試みる。フックは見ない（実際のコマンドは許可されたときだけ走る）
is_unc() { [[ $1 == //* || $1 == \\\\* ]]; }

# フックの中で動かす git。core.fsmonitor を切るのは、cd 先のリポジトリの設定に書かれたコマンドを許可の判断より前に
# 走らせないため。core.quotepath=false は、日本語などを含むパスを "\350\263\207..." と書き換えさせないため
# （書き換わると末尾が " になり、資料/.env のような .env を見逃す）
# GIT_EDITOR=true は、git add -e のようにエディタを開く指定があっても、リポジトリの設定のエディタ（core.editor）を
# 許可の判断より前に起動させないため。GIT_NO_LAZY_FETCH と GIT_TERMINAL_PROMPT は、部分クローンのリポジトリで
# 足りない中身を取りに許可の前にネットワークへ出たり、認証を尋ねて止まったりしないため。
# color.* を切るのは、color.ui=always の設定で差分に色の制御文字が付き、鍵の形の検査が効かなくなるため。
# log.showSignature を切るのは、署名の確認のために設定の gpg.program を走らせないため
g() {
  GIT_EDITOR=true GIT_NO_LAZY_FETCH=1 GIT_TERMINAL_PROMPT=0 git -c core.fsmonitor=false -c core.quotepath=false \
    -c color.ui=false -c color.diff=false -c log.showSignature=false "$@"
}

# 1 行に 1 つのファイル名 $1 のうち、秘密情報のファイル（.env や config.yaml。.example などの見本は除く）を出す。
# commit と push の両方で使う。grep を 2 回起動せず bash の正規表現で見る
sensitive_files() {
  local f
  while IFS= read -r f; do
    [[ $f =~ $SENSITIVE_PATTERN && ! $f =~ $EXCLUDE_PATTERN ]] && printf '%s\n' "$f"
  done <<< "$1"
}

# 引数の文字列 $1 を引用符ごとに語に分け（xargs は ' と " を解釈する。展開はしない）、
# 出力の向け先（2>&1、>/dev/null、> file、<<'EOF'）と末尾の ) } を外して ARGS に入れる。
# 残すと git add が失敗して多めの判定に倒れたり、向け先をファイル名と取り違えたりする。
# 引用符が閉じていない（heredoc で渡すコミットメッセージなど）ときは空になる。
# 第 2 引数に raw を渡すと、向け先を外さずに語に分けるだけにする（commit の引数用。-m '<x> msg' の値を消さないため）
split_args() {
  local w words skip=0
  ARGS=()
  mapfile -t words < <(printf '%s' "$1" | xargs -r printf '%s\n' 2>/dev/null)
  for w in "${words[@]}"; do
    if ((skip)); then skip=0; continue; fi
    if [ "$2" != raw ]; then
      case $w in
        [0-9]'>' | [0-9]'>>' | '>' | '>>' | '<' | '<<' | '<<-' | '<<<' | '&>' | '&>>') skip=1; continue ;;   # 次の語が向け先（<< EOF の EOF も）
        [0-9]'>'* | '>'* | '<'* | '&>'*) continue ;;
      esac
    fi
    while [[ $w == *[\)\}] ]]; do w=${w%?}; done
    [ -n "$w" ] && ARGS+=("$w")
  done
}

# ARGS（split_args の raw で分けた git commit の引数）から、コミットするファイルの指定を PATHS に入れる。
# git commit <path> / -i <path> / -o <path> は、指定した追跡中のファイルを作業ツリーからそのままコミットする。
# あわせて -a / --all を COMMIT_ALL に、ファイルの一覧を別のファイルから読む指定（中身を追えない）を PATHS_UNKNOWN に入れる。
# -m などの値は、向け先の形（'<x> msg'、'>'）でも値として飛ばし、それ以外の向け先だけを外す
commit_paths() {
  local w expect=0 skip=0 dashdash=0
  PATHS=() COMMIT_ALL=0 PATHS_UNKNOWN=0
  for w in "${ARGS[@]}"; do
    if ((expect)); then expect=0; continue; fi
    if ((skip)); then skip=0; continue; fi
    case $w in
      [0-9]'>' | [0-9]'>>' | '>' | '>>' | '<' | '<<' | '<<-' | '<<<' | '&>' | '&>>') skip=1; continue ;;
      [0-9]'>'* | '>'* | '<'* | '&>'*) continue ;;
    esac
    if ((dashdash)); then PATHS+=("$w"); continue; fi
    case $w in
      --) dashdash=1 ;;
      --all) COMMIT_ALL=1 ;;
      --pathspec-from-file=*) PATHS_UNKNOWN=1 ;;
      --pathspec-from-file) PATHS_UNKNOWN=1; expect=1 ;;
      --message | --file | --reuse-message | --reedit-message | --author | --date | --template | --fixup | --squash | --cleanup | --trailer) expect=1 ;;
      --*) ;;
      -?*)
        # 短い指定の組（-am など）。値を取る文字（m F C c t）のうち最初のものが組の最後にあれば、次の語がその値。
        # 途中にあれば値は続けて書かれている（-mmsg）。-a は値を取る文字より前にあるときだけ（-am は -a、-ma は m の値が a）
        [[ ${w#-} =~ ^[^mFCct]*[mFCct]$ ]] && expect=1
        [[ ${w#-} =~ ^[^mFCct]*a ]] && COMMIT_ALL=1
        ;;
      *) PATHS+=("$w") ;;
    esac
  done
}

# 同じコマンドの git init で作られるリポジトリの中なら、その一番上のフォルダを出す（INIT_DIRS は 1 行に 1 つ）
init_dir_for() { # $1=フォルダ
  local d
  while IFS= read -r d; do
    [ -n "$d" ] && [[ $1 == "$d" || $1 == "$d"/* ]] && { printf '%s' "$d"; return 0; }
  done <<< "$INIT_DIRS"
  return 1
}

# コミットされる中身を再現して検査する
check_commit() { # $1=git を実行するフォルダ $2=commit の引数 $3=同じコマンドで先に行う git add（1 行に「フォルダ<TAB>引数」）
  local repo=$1 add_lines=$3 all=0 paths top idx objs initdir tmpdir tmpwin names diff hits note="" adir aargs commit_args
  local all_re='(^|[[:space:]])(-[a-zA-Z]*a[a-zA-Z]*|--all)([[:space:]]|["'"'"'=]|$)'
  is_unc "$repo" && return 0

  # commit の引数から、指定したファイル（git commit <path> / -i / -o）と -a / --all を読む。
  # 語に分けられないとき（heredoc で渡すメッセージで引用符が閉じていない）は、引数の文字列から -a だけを探す
  split_args "$2" raw
  commit_paths
  commit_args=("${PATHS[@]}")
  if [ ${#ARGS[@]} -gt 0 ]; then
    all=$COMMIT_ALL
  else
    [[ $2 =~ $all_re ]] && all=1
  fi

  initdir=$(init_dir_for "$repo") || initdir=""
  # 既にあるリポジトリでの git init（初期化し直し）は普段どおり本物の index で見る。
  # ホームやドライブ直下での git init && git add -A は、許可の前に全ファイルを読むことになるので再現しない
  [ -n "$initdir" ] && [ -e "$initdir/.git" ] && initdir=""
  case $initdir in "$HOME" | /[A-Za-z] | [A-Za-z]: | [A-Za-z]:/) initdir="" ;; esac

  tmpdir=$(mktemp -d) || return 0
  CLEANUP_DIR=$tmpdir
  tmpwin=$(cygpath -m "$tmpdir")
  if [ -n "$initdir" ]; then
    # 同じコマンドの git init で作るリポジトリ（git init && git add -A && git commit）。フックの時点ではまだ無いので、
    # 一時フォルダに作った git で同じフォルダを作業ツリーとして再現する（本物のフォルダには何も作らない）
    top=$initdir
    if ! git init -q "$tmpdir/r" > /dev/null 2>&1; then rm -rf "$tmpdir"; return 0; fi
    export GIT_DIR=$tmpwin/r/.git GIT_WORK_TREE
    GIT_WORK_TREE=$(cygpath -m "$initdir")
    note="（同じコマンドの git init で作るリポジトリとして判定した）"
  elif paths=$(g -C "$repo" rev-parse --show-toplevel --path-format=absolute --git-path index --git-path objects 2>/dev/null); then
    # 1 回の rev-parse で、作業ツリーの最上位・index・objects のパスを 1 行ずつ得る
    mapfile -t paths <<< "$paths"
    top=${paths[0]} idx=${paths[1]} objs=${paths[2]}
    mkdir "$tmpdir/objects"
    [ -f "$idx" ] && cp "$idx" "$tmpdir/index"   # index がまだ無い（最初のコミット前）なら空の index から始まる
    # index は写しを使い、git add が作る blob は一時フォルダに書かせる（本物の .git/objects に未コミットの中身を残さない）。
    # 既にある中身は本物の objects から読む
    export GIT_INDEX_FILE=$tmpwin/index GIT_OBJECT_DIRECTORY=$tmpwin/objects GIT_ALTERNATE_OBJECT_DIRECTORIES=$objs
  else
    # git の外なら commit 自体が失敗するので見ない
    rm -rf "$tmpdir"
    return 0
  fi

  while IFS=$'\t' read -r adir aargs; do
    [ -n "$adir" ] || continue
    is_unc "$adir" && continue   # 共有フォルダへの git add はこのコミットに入らず、git を動かすと接続が起きる
    # 別のリポジトリへの git add は、このコミットに入らない（commit と同じフォルダなら同じリポジトリなので、git で確かめない）
    if [ -n "$initdir" ]; then
      [[ $adir == "$initdir" || $adir == "$initdir"/* ]] || continue
    else
      [ "$adir" = "$repo" ] || [ "$(g -C "$adir" rev-parse --show-toplevel 2>/dev/null)" = "$top" ] || continue
    fi
    split_args "$aargs"
    if [ ${#ARGS[@]} -eq 0 ] || ! g -C "$adir" add "${ARGS[@]}" > /dev/null 2>&1 < /dev/null; then
      # 再現できなければ、コミットしていない変更すべてで判定する（多めに見る側に倒す）
      g -C "$top" add -A > /dev/null 2>&1 < /dev/null
      note+="（同じコマンドの git add を再現できなかったため、コミットしていない変更すべてで判定した）"
    fi
  done <<< "$add_lines"
  # git commit <path> / -i / -o で指定したファイルも入る。実際の git commit と同じく、追跡中のファイルだけ（add -u）
  if ((PATHS_UNKNOWN)); then
    g -C "$top" add -A > /dev/null 2>&1 < /dev/null
    note+="（git commit のファイルの一覧を別のファイルから読む指定なので、コミットしていない変更すべてで判定した）"
  elif [ ${#commit_args[@]} -gt 0 ]; then
    # 追跡中のファイルに一致しない指定があると失敗するが、そのときは実際の git commit も同じエラーで止まり、
    # コミットは起きない。多めの判定には倒さない
    g -C "$repo" add -u -- "${commit_args[@]}" > /dev/null 2>&1 < /dev/null
  fi
  ((all)) && g -C "$top" add -u > /dev/null 2>&1 < /dev/null
  # 名前は消すファイルを除く（git rm --cached .env で追跡をやめるコミットを止めない）
  names=$(g -C "$top" diff --cached --name-only --diff-filter=d --no-ext-diff 2>/dev/null)
  diff=$(g -C "$top" diff --cached --no-ext-diff --no-textconv --no-color 2>/dev/null)
  unset GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_DIR GIT_WORK_TREE
  rm -rf "$tmpdir"
  CLEANUP_DIR=""

  hits=$(sensitive_files "$names")
  if [ -n "$hits" ]; then
    deny "S13-1: このコミットに秘密情報のファイルが入ります（$top）:
$hits
$note
外すには、同じコマンドの git add から外すか、先に別のコマンドで git reset HEAD <file> を実行してから、.gitignore に加えてください（同じコマンドの中の git reset は、この検査には反映されない）。"
  fi

  # 追加される行に秘密の形があるファイル。値は理由に載せない。
  # 「+++ b/ファイル名」を見るのは各ファイルの見出し（diff --git から最初の @@ まで）の中だけにする。
  # 本文で「++ 」から始まる行を足すと差分では「+++ 」になり、見出しと取り違えて検査を飛ばすため
  hits=$(printf '%s\n' "$diff" | RE="$UNIVERSAL_SECRET" awk '
    BEGIN { re = ENVIRON["RE"] }
    /^diff --git / { head = 1; next }
    head && /^\+\+\+ / { f = substr($0, 7); next }
    /^@@/ { head = 0; next }
    !head && /^\+/ && $0 ~ re { print f }' | sort -u | head -5)
  if [ -n "$hits" ]; then
    deny "S13-1: このコミットで追加される行に秘密情報の形（Anthropic のキー、FX_*_SECRET= など）があります（$top）:
$hits
$note
値を環境変数か .env の参照に置き換えてからコミットしてください。"
  fi

  if hash_match_found "$diff"; then
    deny "S13-1: Legacy secret detected in the content about to be committed ($top, SHA256 hash match). Replace with placeholder."
  fi
}

# push される予定のコミットに秘密情報のファイルが無いか
check_push() { # $1=git を実行するフォルダ $2=push の引数
  local repo=$1 w src sha up names hits shown remote="" refspecs=0 unresolved=0 expect="" srcs=() exclude=()
  is_unc "$repo" && return 0
  g -C "$repo" rev-parse --git-dir > /dev/null 2>&1 || return 0

  # 行き先のリモート（位置の引数か --repo）と、送るブランチ（refspec の左側）を読む。--all / --branches / --mirror は全ブランチ
  split_args "$2"
  for w in "${ARGS[@]}"; do
    if [ -n "$expect" ]; then
      [ "$expect" = repo ] && remote=$w
      expect=""
      continue
    fi
    case $w in
      --all | --branches | --mirror) srcs+=(--branches) ;;
      --tags) srcs+=(--tags) ;;
      --repo) expect=repo ;;
      --repo=*) remote=${w#--repo=} ;;
      -o | --push-option | --receive-pack | --exec) expect=value ;;
      -*) ;;
      *)
        if [ -z "$remote" ]; then
          remote=$w
        else
          refspecs=1
          src=${w#+}
          case $src in
            :) srcs+=(--branches); continue ;;   # 「:」だけは、送れるブランチを全部送る
            :* | "") continue ;;                 # :branch は消すだけで、送るコミットは無い
          esac
          src=${src%%:*}
          # ワイルドカード（refs/heads/*:refs/heads/*）は全ブランチとして見る
          if [[ $src == *[*?[]* ]]; then srcs+=(--branches); continue; fi
          # 送るブランチの名前は、確かなコミットの番号（SHA）に直してから git log に渡す。名前のまま渡すと、
          # 「-」で始まる細工した名前（+--output=<file>）を git log の指定として読み、許可の判断より前にファイルを書かせられる。
          # 直せない名前（"$BRANCH" や $(git branch --show-current) のように展開前のもの）は、今のブランチ（HEAD）として見る
          if sha=$(g -C "$repo" rev-parse --verify -q --end-of-options "$src^{commit}" 2>/dev/null); then
            srcs+=("$sha")
          else
            unresolved=1
          fi
        fi
        ;;
    esac
  done
  ((unresolved)) && srcs+=(HEAD)
  # 消すだけの指定（:branch）しかなければ、送るコミットは無い
  ((refspecs)) && [ ${#srcs[@]} -eq 0 ] && return 0
  [ ${#srcs[@]} -eq 0 ] && srcs=(HEAD)
  # 行き先を省いたら、上流のリモート（上流が無ければ origin）
  if [ -z "$remote" ]; then
    up=$(g -C "$repo" rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null)
    remote=${up%%/*}
    [ -n "$remote" ] || remote=origin
  fi

  # 送られるのは、行き先のリモートにまだ無いコミット。URL やパスを直接書いたときと、追加したばかりで何も取ってきて
  # いないリモート（公開ミラーなど）では履歴をすべて見る（空のリモートには履歴が全部送られる）
  [[ $remote == *[/:\\]* ]] || exclude=(--not --remotes="$remote")
  names=$(g -C "$repo" log --name-only --format= --diff-filter=d "${srcs[@]}" "${exclude[@]}" 2>/dev/null)
  hits=$(sensitive_files "$names" | sort -u)
  if [ -n "$hits" ]; then
    # 行き先の URL にトークン（https://user:token@host/...）があれば伏せる。理由の文は会話の記録に残る
    shown=$remote
    [[ $shown == *://*@* ]] && shown="${shown%%://*}://***@${shown#*@}"
    deny "push しようとしているコミット（行き先: $shown）に秘密情報のファイルがあります（$repo）:
$hits

履歴から外すには: git filter-repo --path <file> --invert-paths"
  fi
}

# ----- コマンドを && || ; | と改行で区切り、cd を追いながら git add / commit / push を順に見る -----
CD_RE='^(cd|pushd)[[:space:]]+(--[[:space:]]+)?'"$GIT_OPT_ARG"
GIT_C_RE='^[[:space:]]+-([Cc])[[:space:]]+'"$GIT_OPT_ARG"'(.*)$'   # 組: 1=C か c、2=値、3=値の中の部分、4=残り
GIT_LONG_RE='^[[:space:]]+--[a-z-]+(=[^[:space:];&|]+)?(.*)$'   # --no-pager など（行き先は変えない）
GIT_SUB_RE='^[[:space:]]+([a-z-]+)([[:space:])<>].*)?$'   # サブコマンドの直後は空白・行末のほか ) < > でもよい（git push)、git push>/dev/null）

dir=$( { [ -n "$CWD" ] && cygpath -u "$CWD" 2>/dev/null; } || pwd)
ADD_LINES=""
INIT_DIRS=""
while IFS= read -r seg <&3; do
  # 先頭の ( { ! と then / do / if、VAR=値・env・timeout などを外す（has_git_subcommand と同じ範囲を受ける）
  strip_cmd_prefix "$seg"
  seg=$STRIPPED
  if [[ $seg =~ $CD_RE ]]; then
    dir=$(resolve_dir "$dir" "${BASH_REMATCH[3]}")
    continue
  fi
  [[ $seg =~ ^git([[:space:]].*)$ ]] || continue
  rest=${BASH_REMATCH[1]}
  gdir=$dir
  while :; do
    if [[ $rest =~ $GIT_C_RE ]]; then
      [ "${BASH_REMATCH[1]}" = C ] && gdir=$(resolve_dir "$gdir" "${BASH_REMATCH[2]}")
      rest=${BASH_REMATCH[4]}
    elif [[ $rest =~ $GIT_LONG_RE ]]; then
      rest=${BASH_REMATCH[2]}
    else
      break
    fi
  done
  [[ $rest =~ $GIT_SUB_RE ]] || continue
  sub=${BASH_REMATCH[1]} sub_args=${BASH_REMATCH[2]}
  case $sub in
    init)
      # git init [<dir>] で作るリポジトリを覚える（--bare は作業ツリーが無いので見ない）
      idir=$gdir bare=0 expect=0
      split_args "$sub_args"
      for w in "${ARGS[@]}"; do
        if ((expect)); then expect=0; continue; fi
        case $w in
          --bare) bare=1 ;;
          -b | --initial-branch | --template | --separate-git-dir | --object-format | --ref-format) expect=1 ;;
          -*) ;;
          *) idir=$(resolve_dir "$gdir" "$w") ;;
        esac
      done
      ((bare)) || INIT_DIRS+="$idir"$'\n'
      ;;
    add) ADD_LINES+="$gdir"$'\t'"$sub_args"$'\n' ;;
    commit)
      check_commit "$gdir" "$sub_args" "$ADD_LINES"
      ADD_LINES=""
      ;;
    push) check_push "$gdir" "$sub_args" ;;
  esac
done 3< <(printf '%s\n' "$COMMAND" | sed -E 's/&&|\|\||;|\|/\n/g')
exit 0
