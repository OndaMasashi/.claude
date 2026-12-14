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
#     本物の index の写しを持つ一時の git に同じ git add をかけて、コミットされる中身を再現する。
#     本物の index は変えない。add が作る blob（ファイルの中身）も一時フォルダに書かせ、本物の .git/objects を汚さない。
#   - cd 先のリポジトリで git を動かすので、そのリポジトリの設定に書かれたコマンドが許可の判断より前に走らないよう
#     core.fsmonitor を切り、diff は外部ツールと textconv を使わない（git add は、下の項目のとおり設定を読まない一時の git で行う）。
#     ネットワークの共有フォルダ（//host/share）では git を動かさない。
#   - 同じコマンドの git init で作るリポジトリの最初のコミット（git init && git add -A && git commit）は、
#     一時フォルダの git で同じフォルダを作業ツリーとして再現する。git commit <path> / -i / -o のファイルも入れる。
#   - push は行き先のリモートと送るブランチを引数から読み、そのリモートにまだ無いコミットを見る
#     （別のリモート・別のブランチ・--all。追加したばかりの公開ミラーなら履歴すべて）。
#   - 再現は cd 先のリポジトリの設定（.git/config）を読まない一時の git で行い、その設定のフィルタやコマンドを
#     許可の前に走らせない。検査先を特定できない形（変数のパス、GIT_DIR=、--git-dir、cd - / popd）は、
#     黙って通さず確認を求める（ask）。サブシェルを出たら、入る前の位置に戻して追う。
#   - 止めるときの出力を、非推奨のトップレベル decision:block から hookSpecificOutput.permissionDecision へ移した。
#     理由の文に秘密の値そのものを載せない（以前は一致した行をそのまま理由に入れていた）。
#
# 2026-12-14 変更（improvement_list/2026-12-14_quoted-git-forms.md）:
#   - 引用符と \ で崩した書き方を、bash が実際に動かす語に直してから読む（git "commit"、"git" commit、\git、
#     /usr/bin/git、GIT、"cd" repo、GIT_DIR="a b" git commit、env GIT_"DIR"=x git commit、export GIT_"DIR"=x）。
#   - 行頭のタブの後の入れ子のサブシェルを数え、入れ子の後は絶対パスへの cd でも位置不明を解かない。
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

# 許可の判断と理由を出して終わる
emit_decision() { # $1=deny か ask $2=理由
  jq -nc --arg d "$1" --arg r "$2" \
    '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: $d, permissionDecisionReason: $r}}' | tr -d '\r'
  exit 0
}
deny() { emit_decision deny "$1"; }
ask() { emit_decision ask "$1"; }   # 止めずに、本人に確認を求める（検査先を特定できないとき）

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
# 入口は緩くふるう（git と commit / push の語があるかだけ）。細かい判定を入口と本体の 2 か所に持つと、
# 入口だけで見落とす（env "GIT_DIR=..." git commit、git "--git-dir=..." commit）ので、判定は本体のループに集める。
# 小文字にそろえ、文字のあいだに引用符と \ が挟まっていても見る（git c"omm"it、git co\mmit、GIT commit も本体へ回す）。
# 引用符と \ を ${COMMAND//[\"\'\\]/} で外してから見ると、bash の置き換えは大きな文字列で時間が 2 乗に延びる
# （118KB の heredoc で約 9 秒）ので、外さずに正規表現で見る
QUOTES='["'"'"'\\]*'   # 語の文字のあいだに挟まってよい引用符と \ の並び（bash は外して読む）
ENTRY_GIT_RE="g${QUOTES}i${QUOTES}t"
ENTRY_COMMIT_PUSH_RE="c${QUOTES}o${QUOTES}m${QUOTES}m${QUOTES}i${QUOTES}t|p${QUOTES}u${QUOTES}s${QUOTES}h"
ENTRY=${COMMAND,,}
[[ $ENTRY =~ $ENTRY_GIT_RE && $ENTRY =~ $ENTRY_COMMIT_PUSH_RE ]] || exit 0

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
  # $HOME と $PWD だけは、先頭にあるときに限ってその時点の値に展開して追う（それ以外の変数は追えないので、
  # 呼び出し側で確認を求める）。$HOMEDRIVE や $HOMEPATH を $HOME と取り違えないよう、直後が / か終わりのときだけ。
  # 置き換える値は引用符で囲む（bash 5.2 では、引用符の無い置き換え後の値の & が一致した部分に化けるため）
  case $p in
    '${HOME}' | '$HOME') p=$HOME ;;
    '${HOME}/'* | '$HOME/'*) p="$HOME/${p#*/}" ;;
    '${PWD}' | '$PWD') p=$1 ;;
    '${PWD}/'* | '$PWD/'*) p="$1/${p#*/}" ;;
  esac
  case $p in
    "" | -) p=$1 ;;                     # cd - は追わない（呼び出し側で確認を求める）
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

# コミットされる中身を再現して検査する。
# 再現は、cd 先のリポジトリの設定（.git/config）を読まない一時の git で行う。その設定に書かれたフィルタや
# コマンドを、許可の判断より前に走らせないため（ダウンロードした zip のように、他人が設定を仕込めるフォルダがある）。
# 一時の git は、本物の index の写し・HEAD のコミット・除外の一覧（info/exclude）だけを持ち、中身は本物の objects から読む。
# ユーザー全体の設定（~/.gitconfig）は本人のものなので、そのまま使う
check_commit() { # $1=git を実行するフォルダ $2=commit の引数 $3=同じコマンドで先に行う git add（1 行に「フォルダ<TAB>引数」）
  local repo=$1 add_lines=$3 all=0 paths top idx objs exclude objfmt head initdir tmpdir tmpwin gd kept="" names diff hits note="" adir aargs commit_args
  local safe key val f fmtver build_failed=0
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

  if [ -n "$initdir" ]; then
    top=$initdir
  elif paths=$(g -C "$repo" rev-parse --show-toplevel --show-object-format --path-format=absolute \
      --git-path index --git-path objects --git-path info/exclude 2>/dev/null); then
    # 1 回の rev-parse で、作業ツリーの最上位・中身の形式・index・objects・除外の一覧のパスを 1 行ずつ得る
    mapfile -t paths <<< "$paths"
    top=${paths[0]} objfmt=${paths[1]} idx=${paths[2]} objs=${paths[3]} exclude=${paths[4]}
    head=$(g -C "$repo" rev-parse -q --verify 'HEAD^{commit}' 2>/dev/null)   # 最初のコミット前なら空
  else
    # git の外。フォルダがあれば commit 自体が失敗するので見ない。フォルダが無いなら、同じコマンドの途中で作られる
    # （git clone、git worktree add）か、行き先を読み違えた（cd -P など）ので、黙って通さず確認を求める
    [ -d "$repo" ] || mark_unsure "検査先のフォルダ（$repo）がフックの時点では無い"
    return 0
  fi

  # このコミットに入る git add を、一時の git に向ける前に本物のリポジトリで選ぶ
  # （別のリポジトリへの git add は入らない。commit と同じフォルダなら同じリポジトリなので、git で確かめない）
  while IFS=$'\t' read -r adir aargs; do
    [ -n "$adir" ] || continue
    is_unc "$adir" && continue   # 共有フォルダへの git add はこのコミットに入らず、git を動かすと接続が起きる
    if [ -n "$initdir" ]; then
      [[ $adir == "$initdir" || $adir == "$initdir"/* ]] || continue
    else
      [ "$adir" = "$repo" ] || [ "$(g -C "$adir" rev-parse --show-toplevel 2>/dev/null)" = "$top" ] || continue
    fi
    kept+="$adir"$'\t'"$aargs"$'\n'
  done <<< "$add_lines"

  tmpdir=$(mktemp -d) || return 0
  CLEANUP_DIR=$tmpdir
  tmpwin=$(cygpath -m "$tmpdir")
  if [ -n "$initdir" ]; then
    # 同じコマンドの git init で作るリポジトリ（git init && git add -A && git commit）。フックの時点ではまだ無いので、
    # 一時フォルダに作った空の git で同じフォルダを作業ツリーとして再現する（本物のフォルダには何も作らない）
    if ! git init -q "$tmpdir/r" > /dev/null 2>&1; then rm -rf "$tmpdir"; CLEANUP_DIR=""; return 0; fi
    export GIT_DIR=$tmpwin/r/.git GIT_WORK_TREE
    GIT_WORK_TREE=$(cygpath -m "$initdir")
    note="（同じコマンドの git init で作るリポジトリとして判定した）"
  else
    # 設定を写さない一時の git を組み立てる。add が作る blob（ファイルの中身）もここに書かれ、本物の .git/objects は汚れない
    gd=$tmpdir/g
    # 本物の設定のうち、コマンドを走らせない値だけを写す（Windows の git が持つ core.filemode=false などが無いと、
    # 実行権の差だけのファイルを変更ありと取り違える）。値は決まった語に限り、設定の書き換えを紛れ込ませない
    safe=$(g -C "$repo" config --get-regexp '^core\.(filemode|ignorecase|symlinks|autocrlf|safecrlf|precomposeunicode)$' 2>/dev/null)
    fmtver=0
    [ "$objfmt" = sha256 ] && fmtver=1
    mkdir -p "$gd/objects" "$gd/refs/heads" "$gd/refs/tags" "$gd/info" || build_failed=1
    {
      printf '[core]\n\trepositoryformatversion = %s\n\tbare = false\n' "$fmtver"
      while read -r key val; do
        if [[ ${val,,} =~ ^(true|false|input|warn|yes|no|on|off|0|1)$ ]]; then printf '\t%s = %s\n' "${key#core.}" "$val"; fi
      done <<< "$safe"
      if [ "$objfmt" = sha256 ]; then printf '[extensions]\n\tobjectformat = sha256\n'; fi
    } > "$gd/config" || build_failed=1
    if [ -n "$head" ]; then printf '%s\n' "$head" > "$gd/HEAD"; else printf 'ref: refs/heads/main\n' > "$gd/HEAD"; fi || build_failed=1
    # index がまだ無い（最初のコミット前）なら空の index から始まる。分割 index（core.splitIndex）なら、
    # index が指す sharedindex.* も写す（写さないと git が index を読めず、検査が空振りする）
    if [ -f "$idx" ]; then cp "$idx" "$gd/index" || build_failed=1; fi
    for f in "${idx%/*}"/sharedindex.*; do
      if [ -f "$f" ]; then cp "$f" "$gd/" || build_failed=1; fi
    done
    if [ -f "$exclude" ]; then cp "$exclude" "$gd/info/exclude" || build_failed=1; fi
    # top と objs は git が出したパスなので、もう C:/ の形になっている（cygpath で直さない）
    export GIT_DIR=$tmpwin/g GIT_WORK_TREE=$top GIT_ALTERNATE_OBJECT_DIRECTORIES=$objs
  fi

  while IFS=$'\t' read -r adir aargs; do
    [ -n "$adir" ] || continue
    split_args "$aargs"
    if [ ${#ARGS[@]} -eq 0 ] || ! g -C "$adir" add "${ARGS[@]}" > /dev/null 2>&1 < /dev/null; then
      # 再現できなければ、コミットしていない変更すべてで判定する（多めに見る側に倒す）
      g -C "$top" add -A > /dev/null 2>&1 < /dev/null
      note+="（同じコマンドの git add を再現できなかったため、コミットしていない変更すべてで判定した）"
    fi
  done <<< "$kept"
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
  names=$(g -C "$top" diff --cached --name-only --diff-filter=d --no-ext-diff 2>/dev/null) || build_failed=1
  diff=$(g -C "$top" diff --cached --no-ext-diff --no-textconv --no-color 2>/dev/null) || build_failed=1
  unset GIT_DIR GIT_WORK_TREE GIT_ALTERNATE_OBJECT_DIRECTORIES
  rm -rf "$tmpdir"
  CLEANUP_DIR=""
  # 一時の git を組み立てられなかった、または差分を出せなかったなら、「検査して問題なし」と区別できないので確認を求める
  if ((build_failed)); then
    mark_unsure "検査用の一時の git が失敗した（$top）"
    return 0
  fi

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
# 組: 1=cd か pushd、2=-P / -L などの指定、3=--、4=行き先
CD_RE='^(cd|pushd)([[:space:]]+-[PLe@]+)*[[:space:]]+(--[[:space:]]+)?'"$GIT_OPT_ARG"
GIT_C_RE='^[[:space:]]+-([Cc])[[:space:]]+'"$GIT_OPT_ARG"'(.*)$'   # 組: 1=C か c、2=値、3=値の中の部分、4=残り
# 値を空白で区切る全体の指定（--git-dir <path> など）。組: 1=名前、2=値、3=値の中の部分、4=残り
GIT_VALOPT_RE='^[[:space:]]+--(git-dir|work-tree|namespace)[[:space:]]+'"$GIT_OPT_ARG"'(.*)$'
GIT_LONG_RE='^[[:space:]]+--[a-z-]+(=[^[:space:];&|]+)?(.*)$'   # --no-pager など（行き先は変えない）
GIT_FLAG_RE='^[[:space:]]+-[A-Za-z]([[:space:]].*)$'   # -P（--no-pager）のような値を取らない 1 文字の全体指定

# サブシェルの始まり（( で始まる断片。{ ( や ! ( も）と終わり（) で終わる断片。後ろに >/dev/null 2>&1 や & や } が続いてもよい）
SUB_OPEN_RE='^[[:space:]{!]*\('
SUB_CLOSE_RE='\)[[:space:]]*(([0-9]*[<>]+&?[^[:space:]]*|&)[[:space:]]*)*\}?[[:space:]]*$'
# 次の 3 つは、tokenize で引用符と \ を外した語に当てる。語の先頭で見るので、コミットメッセージの途中の語
# （-m "doc GIT_DIR=x"）には反応せず、引用符で崩した書き方（GIT_"DIR"=x、"GIT_DIR=a b"、--"git-dir"=x）は拾う。
# メッセージが GIT_DIR= や --git-dir で始まるときだけ、確認が増える
GIT_ENV_WORD_RE='^[{!]*GIT_(DIR|WORK_TREE|INDEX_FILE|COMMON_DIR|OBJECT_DIRECTORY)='   # git の行き先や中身を変える環境変数
GIT_DIR_OPT_WORD_RE='^--(git-dir|work-tree)(=|$)'
COMMIT_PUSH_WORD_RE='^(commit|push)$'
# 語に分ける前のふるい。語に分けるのは遅く、長い 1 行で時間が大きく延びる（40KB の 1 行で直す前の 5 倍）ので、
# GIT_ENV_WORD_RE・GIT_DIR_OPT_WORD_RE に合う語がありうる断片だけを分ける。字のあいだに引用符と \ を挟んでもよい（GIT_"DIR"、--"git-dir"）
GIT_ENV_LOOSE_RE="G${QUOTES}I${QUOTES}T${QUOTES}_${QUOTES}(D${QUOTES}I${QUOTES}R|W${QUOTES}O${QUOTES}R${QUOTES}K|I${QUOTES}N${QUOTES}D${QUOTES}E${QUOTES}X|C${QUOTES}O${QUOTES}M${QUOTES}M${QUOTES}O${QUOTES}N|O${QUOTES}B${QUOTES}J${QUOTES}E${QUOTES}C${QUOTES}T)"
GIT_DIR_OPT_LOOSE_RE="-${QUOTES}-${QUOTES}(g${QUOTES}i${QUOTES}t${QUOTES}-${QUOTES}d${QUOTES}i${QUOTES}r|w${QUOTES}o${QUOTES}r${QUOTES}k${QUOTES}-${QUOTES}t${QUOTES}r${QUOTES}e${QUOTES}e)"
TOKENIZE_MAX=8000   # これより長い断片は語に分けず、どの語も合うものとして扱う（確認を求める側に倒す）
UNSURE_MSG="秘密情報の検査: この git commit / push がどのリポジトリで、どの中身で動くかを、フックが特定できない（変数のパス、GIT_DIR= などの環境変数、--git-dir / --work-tree、cd - / popd、入れ子のサブシェル、まだ無いフォルダ、読み取れない書き方、検査の失敗のどれか）。コミット・push される中身に .env や鍵の形が無いことを確かめてから許可してください。決まったパスへの cd か git -C で書くと、フックが自動で検査する。"
PENDING_ASK=0 PENDING_WHY=""

# 確認を求める理由を覚えておく（その場では出さず、コマンドの最後まで検査してから出す。後ろに止めるべきコミットがあれば、
# そちらの deny が先に出る）
mark_unsure() {
  PENDING_ASK=1
  [ -n "$PENDING_WHY" ] || PENDING_WHY=$1
}

# 断片 $1 を語に分け、引用符と \ を外した語を TOKENS に入れる（"GIT_DIR=a b" は GIT_DIR=a b の 1 語、GIT_"DIR"=x は GIT_DIR=x）
tokenize() {
  local s=$1 len
  TOKENS=() TOKENS_OVERFLOW=0
  # 1 語ごとに残りの文字列を写し直すので、時間は長さの 2 乗で延びる。長すぎる断片は分けない（has_token は常に「合う」）
  if ((${#s} > TOKENIZE_MAX)); then TOKENS_OVERFLOW=1; return 0; fi
  while [ -n "$s" ]; do
    if [[ $s =~ $SHELL_WORD_RE ]]; then
      len=${#BASH_REMATCH[0]}
      dequote "${BASH_REMATCH[1]}"
      TOKENS+=("$DEQUOTED")
    elif [[ $s =~ ^[[:space:]]*. ]]; then
      len=${#BASH_REMATCH[0]}   # 語にならない 1 文字（閉じていない引用符、( ) など）を飛ばす
    else
      # 文字として読めないバイト（UTF-8 でない）には . も合わない。何も進まないと回り続けてフックが時間切れまで返らないので、
      # 1 文字ずつ必ず進める（何も指定しないと、Git Bash の文字の設定は C.UTF-8）
      len=1
    fi
    s=${s:len}
  done
}

# TOKENS に、正規表現 $1 に合う語があるか（長すぎて語に分けなかった断片では、合うものとして扱う）
has_token() {
  local t
  ((TOKENS_OVERFLOW)) && return 0
  for t in "${TOKENS[@]}"; do
    [[ $t =~ $1 ]] && return 0
  done
  return 1
}

# 断片 $1 の先頭の語（コマンド名）から引用符・\ を外し、cd / pushd / popd / git なら、その素の名前に書き直して
# NORMALIZED に入れる（"git"、\git、g\it、$'git'、"cd"、c\d を見落とさないため）。
# git はパス（/usr/bin/git、C:\...\git.exe）でも動き、大文字小文字と .exe を区別しない（Windows では GIT も git.exe を起動する）。
# cd / pushd / popd は bash の組み込みなので、名前そのもの（小文字・パス無し）のときだけ（./tools/cd は別のコマンド）
normalize_cmd_word() {
  local s=$1 w as_escape len
  NORMALIZED=$s
  [[ $s =~ $SHELL_WORD_RE ]] || return 0
  len=${#BASH_REMATCH[0]}
  w=${BASH_REMATCH[1]//\$[\"\']/\"}
  w=${w//[\"\']/}
  as_escape=${w//\\/}   # \ を文字の前の飾りとして外した名前（g\it は git、c\d は cd）
  case $as_escape in cd | pushd | popd) NORMALIZED=$as_escape${s:len}; return 0 ;; esac
  # \ はパスの区切り（"C:\...\git.exe"）にも飾り（g\it）にもなる。まとめて外すと前者を、パスとして切ると後者を
  # 見落とすので、両方の読み方で見て、どちらかが git なら書き直す
  for w in "${w##*[/\\]}" "${as_escape##*/}"; do
    w=${w//\\/}
    case ${w,,} in git | git.exe) NORMALIZED=git${s:len}; return 0 ;; esac
  done
}

# 区切った 1 つの断片の git を見る。$1=先頭の飾りを外した断片 $2=GIT_DIR= などを前に付けていれば 1
handle_git() {
  local seg=$1 unsure=$2 rest gdir sub="" sub_args="" idir bare expect w len
  [[ $seg =~ ^git([[:space:]].*)$ ]] || return 0
  rest=${BASH_REMATCH[1]}
  ((DIR_UNKNOWN || NEST_UNKNOWN)) && unsure=1
  # --git-dir / --work-tree（--"git-dir" のように崩した形も）。語に分けるのは、それらしい字の並びがあるときだけ
  if [[ $seg =~ $GIT_DIR_OPT_LOOSE_RE ]]; then
    tokenize "$seg"
    has_token "$GIT_DIR_OPT_WORD_RE" && unsure=1
  fi
  gdir=$dir
  while :; do
    if [[ $rest =~ $GIT_C_RE ]]; then
      [ "${BASH_REMATCH[1]}" = C ] && gdir=$(resolve_dir "$gdir" "${BASH_REMATCH[2]}")
      rest=${BASH_REMATCH[4]}
    elif [[ $rest =~ $GIT_FLAG_RE ]]; then
      rest=${BASH_REMATCH[1]}
    elif [[ $rest =~ $GIT_VALOPT_RE ]]; then
      rest=${BASH_REMATCH[4]}
    elif [[ $rest =~ $GIT_LONG_RE ]]; then
      rest=${BASH_REMATCH[2]}
    else
      break
    fi
  done
  [[ $gdir == *[\$\`]* ]] && unsure=1   # $HOME・$PWD 以外の変数やコマンドの置き換えが残った
  # サブコマンドは引用符と \ を外して読む（git "commit"、git c"omm"it、git co\mmit も commit）。
  # 直後は空白・行末のほか ) < > でもよい（git push)、git push>/dev/null。語はそこで切れる）
  if [[ $rest =~ $SHELL_WORD_RE ]]; then
    len=${#BASH_REMATCH[0]}
    dequote "${BASH_REMATCH[1]}"
    [[ $DEQUOTED =~ ^[a-z][a-z-]*$ ]] && sub=$DEQUOTED sub_args=${rest:len}
  fi
  # 行き先を特定できない git で commit / push をするなら、黙って通さず確認を求める（理由を覚えて、検査は続ける）。
  # サブコマンドを読み取れない（引用符で囲んだ全体の指定など）のに、断片のどこかに commit / push の語があるときも同じ。
  # 語に分けるのは、ここに来たときだけ（ふつうの git commit / push では分けない）
  if ((unsure)) || [ -z "$sub" ]; then
    if [[ $sub == commit || $sub == push ]]; then
      mark_unsure "${seg:0:120}"
      return 0
    fi
    tokenize "$seg"
    if has_token "$COMMIT_PUSH_WORD_RE"; then
      mark_unsure "${seg:0:120}"
      return 0
    fi
  fi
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
    add)
      # 行き先を特定できない add（git -C "$X" add .env）は再現に入れられないので、続く commit で確認を求める
      ((unsure)) && ADD_UNSURE=${seg:0:120}
      ADD_LINES+="$gdir"$'\t'"$sub_args"$'\n'
      ;;
    commit)
      [ -n "$ADD_UNSURE" ] && mark_unsure "$ADD_UNSURE"
      check_commit "$gdir" "$sub_args" "$ADD_LINES"
      ADD_LINES="" ADD_UNSURE=""
      ;;
    push) check_push "$gdir" "$sub_args" ;;
  esac
}

dir=$( { [ -n "$CWD" ] && cygpath -u "$CWD" 2>/dev/null; } || pwd)
ADD_LINES=""
INIT_DIRS=""
DIR_UNKNOWN=0   # cd - や popd の後は、どこにいるか追えない（絶対パスへ移れば戻る）
NEST_UNKNOWN=0  # 入れ子のサブシェルの後は、どこにいるか追えない（中の cd は外に効かないので、絶対パスへ移っても戻さない）
GIT_ENV_SEEN=0  # GIT_DIR= などをどこかで設定した
SUB_DIR=""      # サブシェルに入る前の位置（1 段だけ）
ADD_UNSURE=""   # 行き先を特定できない git add があった（その断片）
while IFS= read -r raw <&3; do
  # GIT_DIR などは、別の文で設定（export GIT_DIR=... && git commit、GIT_DIR=...; git commit）しても
  # 後ろの git に効くので、一度見たら以後ずっと「行き先を特定できない」とする（語の先頭だけを見る）。
  # 語に分けるのは遅い（短い行 1000 行で約 0.9 秒）ので、GIT_ の字が並ぶ断片だけを分ける
  if [[ $raw =~ $GIT_ENV_LOOSE_RE ]]; then
    tokenize "$raw"
    has_token "$GIT_ENV_WORD_RE" && GIT_ENV_SEEN=1
  fi
  gitenv=$GIT_ENV_SEEN
  # サブシェルの位置は 1 段だけ覚える。入れ子（2 段目の ( ）になったら、位置を追えないので確認を求める側に倒す
  # （先頭の ( を数えるとき、タブも空白と同じに飛ばす）
  if [[ $raw =~ $SUB_OPEN_RE ]]; then
    lead=${raw%%[![:space:]({!]*}
    opens=${lead//[!(]/}
    if [ -n "$SUB_DIR" ] || ((${#opens} > 1)); then NEST_UNKNOWN=1; else SUB_DIR=$dir; fi
  fi
  # 先頭の ( { ! と then / do / if、VAR=値・env・timeout などを外し、コマンド名の引用符などを外す
  strip_cmd_prefix "$raw"
  normalize_cmd_word "$STRIPPED"
  seg=$NORMALIZED
  if [[ $seg =~ $CD_RE ]]; then
    target=${BASH_REMATCH[4]}
    case $target in
      -) DIR_UNKNOWN=1 ;;
      # 絶対パス・ホームへ移れば、cd - や popd で分からなくなった位置もはっきりする
      /* | [A-Za-z]:* | '"/'* | '"'[A-Za-z]:* | "'/"* | '~' | '~/'* | '$HOME' | '$HOME/'* | '${HOME}'*) DIR_UNKNOWN=0 ;;
    esac
    dir=$(resolve_dir "$dir" "$target")
  elif [[ $seg =~ ^cd[[:space:]]*$ ]]; then
    dir=$HOME   # 引数の無い cd はホームへ移る
    DIR_UNKNOWN=0
  elif [[ $seg =~ ^popd([[:space:]]|$) ]]; then
    DIR_UNKNOWN=1
  else
    handle_git "$seg" "$gitenv"
  fi
  # サブシェルの終わりの後は、入る前の位置に戻す（(cd x && git add y) && git commit の commit は元の位置で動く）
  if [ -n "$SUB_DIR" ] && [[ $raw =~ $SUB_CLOSE_RE ]]; then
    dir=$SUB_DIR
    SUB_DIR=""
  fi
done 3< <(printf '%s\n' "$COMMAND" | sed -E 's/&&|\|\||;|\|/\n/g')
# 最後まで止めるべきものが無く、特定できない commit / push があったときだけ、確認を求める
((PENDING_ASK)) && ask "$UNSURE_MSG（該当: $PENDING_WHY）"
exit 0
