#!/bin/bash
# 安全フック（block-rm / post-commit-simplify / plan-brainstorm / block-secrets）の試験。
# 各ケースに期待値（deny / ask / 通過 / 誘導）を書き、合否を出す。
#
# 使い方: bash ~/.claude/hooks/tests/hooks-test.sh [フックのフォルダ]
#   フォルダを省くと、この台本の 1 つ上（~/.claude/hooks）を試す。
#   フックを直すときは、写しのフォルダで直して写しを先に試し、合格してから本物へ写す（本物のフックは Bash を打つたびに動く）。
#   足した試験が直す前の版で落ちることも確かめる（試験が穴を捕まえている証拠）。
#   KEEP=1 を付けると、試験用のリポジトリを消さずに残す（場所は最後に出す）。
# 終了コード: 不合格が 1 件でもあれば 1
#
# 鍵の形の文字列は、この台本に直接書かない（このファイルをコミットすると block-secrets.sh に止められる）。実行時に組み立てる
H=${1:-$(cd "$(dirname "$0")/.." && pwd)}
pass=0 fail=0

judge() { # $1=期待 $2=実際 $3=ラベル
  if [ "$1" = "$2" ]; then pass=$((pass + 1)); printf '  OK   %-8s %s\n' "$2" "$3"
  else fail=$((fail + 1)); printf '  NG   期待=%s 実際=%s  %s\n' "$1" "$2" "$3"; fi
}
run_hook() { # $1=フック $2=コマンド $3=cwd（Windows 形式）
  # コマンドは標準入力で jq に渡す。引数で渡すと、Git Bash が / で始まる語や「C:/...」を含む文字列を Windows のパス（の並び）に
  # 書き換えたり、Windows のコマンド行の上限（約 32K 字）を超える長いコマンドで jq が起動できなかったりする
  printf '%s' "$2" | MSYS_NO_PATHCONV=1 jq -Rsc --arg d "${3:-}" '{tool_name:"Bash",tool_input:{command:.},cwd:$d,session_id:"t"}' | bash "$H/$1.sh" 2>&1 | tr -d '\r'
}
decision() { # 出力から判定を取り出す
  local out=$1
  [ -z "$out" ] && { echo 通過; return; }
  local d
  d=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision // (if .hookSpecificOutput.additionalContext then "誘導" else "?" end)' 2>/dev/null)
  echo "${d:-壊れたJSON}"
}

echo "### block-rm"
while IFS='|' read -r exp cmd; do
  judge "$exp" "$(decision "$(run_hook block-rm "$cmd")")" "$cmd"
done <<'EOF'
deny|rm -rf /tmp/x
deny|rm -fr /tmp/x
deny|rm -r -f /tmp/x
deny|rm -Rf /tmp/x
deny|rm --recursive --force /tmp/x
deny|rm  -rf /tmp/x
deny|rm -f -r /tmp/x
deny|rm -rfv /tmp/x
deny|cd /tmp && rm -rf x
deny|true; rm -rf x
deny|(rm -rf x)
deny|echo $(rm -rf x)
deny|sudo rm -rf x
deny|ls | xargs rm -rf
deny|ls | xargs -0 rm -rf
deny|find . -name x -exec rm -rf {} +
deny|bash -c "rm -rf x"
deny|/bin/rm -rf x
deny|\rm -rf x
deny|echo ok && rm -f a && rm -rf b
deny|echo 'do not rm -rf'
通過|rm -f file.txt
通過|rm file.txt
通過|rm -r dir
deny|git rm -rf --cached x
通過|find x -delete
通過|grep -rf patterns.txt .
通過|npm rm foo
通過|rmdir empty
通過|ls -la
deny|for d in a b; do rm -rf "$d"; done
deny|while true; do rm -rf x; done
deny|if true; then rm -rf x; fi
deny|if true; then echo; else rm -rf x; fi
deny|{ rm -rf x; }
deny|! rm -rf x
deny|find . -execdir rm -rf {} +
deny|ls | xargs -n 1 rm -rf
deny|ls | xargs -I {} rm -rf {}
deny|env rm -rf x
deny|timeout 5 rm -rf x
deny|X=1 rm -rf x
deny|rm --rec --force x
deny|rm --recursive --forc x
deny|rm.exe -rf x
通過|rm -r --dir x
通過|rm --interactive=never -r x
通過|git rm -r -f x
deny|eval rm -rf x
deny|nice rm -rf x
deny|nice -n 10 rm -r -f x
deny|busybox rm -rf x
deny|sudo -u a rm -rf x
deny|sudo -u a rm -r -f x
deny|parallel rm -rf ::: a b
deny|"rm" -rf x
deny|"rm" -r -f x
deny|/usr/bin/env rm -r -f x
deny|rm "-rf" x
deny|rm \-r \-f x
deny|rm -r "--force" x
通過|echo hello
通過|printf 'rm -r x'
EOF
# 行の継ぎ（行末の \ と改行）で -f を次の行に書いた形
judge deny "$(decision "$(run_hook block-rm "$(printf 'rm -r \\\n -f x')")")" "行の継ぎで -f が次の行"
# 複数行（2 行目に rm -rf）
judge deny "$(decision "$(run_hook block-rm "$(printf 'echo a\nrm -rf x')")")" "複数行の 2 行目"
# 複数行で、途中の行の最後の語が --force（Windows 版 jq の CRLF で見落とさないか）
judge deny "$(decision "$(run_hook block-rm "$(printf 'rm -r x --force\necho done')")")" "複数行の途中の行末が --force"

echo "### post-commit-simplify"
while IFS='|' read -r exp cmd; do
  judge "$exp" "$(decision "$(run_hook post-commit-simplify "$cmd")")" "$cmd"
done <<'EOF'
誘導|git commit -m x
誘導|cd /c/work/a && git commit -m x
誘導|git -C /c/work/a commit -m x
誘導|git -C "/c/work/my repo" commit -m x
誘導|git add . && git commit -m x
誘導|git -c user.name=t commit -m x
誘導|git add a; git commit -F - <<'X'
誘導|HUSKY=0 git commit -m x
誘導|env git commit -m x
誘導|git --no-pager commit -m x
誘導|if git commit -m x; then echo ok; fi
誘導|true && { git commit -m x; }
通過|echo "git commit -m x"
通過|git commit-tree abc
通過|git status
通過|grep 'git commit' log.txt
EOF

echo "### plan-brainstorm"
out=$(echo '{}' | bash "$H/plan-brainstorm.sh" | tr -d '\r')
judge 誘導 "$(decision "$out")" "EnterPlanMode で additionalContext を出す"
judge PreToolUse "$(printf '%s' "$out" | jq -r .hookSpecificOutput.hookEventName)" "hookEventName"

echo "### block-secrets（使い捨てのリポジトリで試す）"
T=$(mktemp -d) && cd "$T" || exit 1
[ -n "$KEEP" ] || trap 'cd / && rm -rf "$T"' EXIT
K="sk-ant-""api03-"$(printf 'A%.0s' $(seq 30))
mk() { git init -q "$1" && git -C "$1" config user.email t@example.invalid && git -C "$1" config user.name t && git -C "$1" config commit.gpgsign false; }
# repo: 追跡中の app.js / config.js。作業中の変更として app.js（無害）・.env（未追跡）・leak.txt（未追跡・鍵の形）・config.js（追跡中・鍵の形）
mk repo
printf 'console.log(1)\n' > repo/app.js; printf 'module.exports = {}\n' > repo/config.js
git -C repo add . && git -C repo commit -qm init
printf 'console.log(2)\n' >> repo/app.js
printf 'FOO=bar\n' > repo/.env
printf 'const k = "%s"\n' "$K" > repo/leak.txt
printf 'module.exports = { k: "%s" }\n' "$K" > repo/config.js
printf 'FOO=\n' > repo/.env.example
# 「++ 」で始まる行に鍵の形（差分では「+++ 」になり、ファイルの見出しと紛らわしい）
printf '++ k = "%s"\n' "$K" > repo/plus.txt
# repo2: push 先あり。まだ push していないコミットに .env
git init -q --bare remote.git
mk repo2
printf 'a\n' > repo2/a.txt; git -C repo2 add a.txt; git -C repo2 commit -qm a; git -C repo2 branch -M main
git -C repo2 remote add origin ../remote.git; git -C repo2 push -q -u origin main 2>/dev/null
printf 'X=1\n' > repo2/.env; git -C repo2 add .env; git -C repo2 commit -qm env
# repo5: push 済みで、未 push のコミットなし
mk repo5
printf 'a\n' > repo5/a.txt; git -C repo5 add a.txt; git -C repo5 commit -qm a; git -C repo5 branch -M main
git -C repo5 remote add origin ../remote.git; git -C repo5 push -q -u origin main:other 2>/dev/null
# repo3: .env をステージ済み（以前の検査でも止まる形）
mk repo3
printf 'a\n' > repo3/a.txt; git -C repo3 add a.txt; git -C repo3 commit -qm a
printf 'X=1\n' > repo3/.env; git -C repo3 add .env
# 空白を含むパスのリポジトリ（.env をステージ済み）
mk "sp ace"
printf 'X=1\n' > "sp ace/.env"; git -C "sp ace" add .env
# repo6: 日本語のフォルダの下に .env（未追跡）
mk repo6
printf 'a\n' > repo6/a.txt; git -C repo6 add a.txt; git -C repo6 commit -qm a
mkdir -p "repo6/資料"; printf 'X=1\n' > "repo6/資料/.env"
# repo9: push 済みで、未 push のコミットに日本語のフォルダの下の .env
mk repo9
printf 'a\n' > repo9/a.txt; git -C repo9 add a.txt; git -C repo9 commit -qm a; git -C repo9 branch -M main
git -C repo9 remote add origin ../remote.git; git -C repo9 push -q -u origin main:other9 2>/dev/null
mkdir -p "repo9/資料"; printf 'X=1\n' > "repo9/資料/.env"; git -C repo9 add -A; git -C repo9 commit -qm env
# repo7: 追跡していた .env を git rm --cached で外しただけ（追跡をやめるコミット）
mk repo7
printf 'X=1\n' > repo7/.env; git -C repo7 add .env; git -C repo7 commit -qm env; git -C repo7 rm -q --cached .env
# repo8: リポジトリの設定に、git が呼ぶコマンド（core.fsmonitor と diff.external）。呼ばれたら目印のファイルを作る
mk repo8
printf 'a\n' > repo8/a.txt; git -C repo8 add a.txt; git -C repo8 commit -qm a
M8="$T/marker"
printf '#!/bin/sh\ntouch "%s-fsmonitor"\n' "$M8" > "$T/fsm.sh"; printf '#!/bin/sh\ntouch "%s-extdiff"\n' "$M8" > "$T/ext.sh"
git -C repo8 config core.fsmonitor "$(cygpath -m "$T/fsm.sh")"; git -C repo8 config diff.external "$(cygpath -m "$T/ext.sh")"
printf '#!/bin/sh\ntouch "%s-editor"\n' "$M8" > "$T/ed.sh"; git -C repo8 config core.editor "$(cygpath -m "$T/ed.sh")"
printf 'b\n' >> repo8/a.txt
# newproj: まだ git でないフォルダ（.env と app.js）。newproj4 は .gitignore で .env を除外済み
mkdir -p newproj newproj4
printf 'X=1\n' > newproj/.env; printf 'a\n' > newproj/app.js
printf 'X=1\n' > newproj4/.env; printf 'a\n' > newproj4/app.js; printf '.env\n' > newproj4/.gitignore
# repo10: .env を含む履歴を origin へ push 済み。何も取ってきていない空のリモート pub（公開ミラーの想定）を追加
git init -q --bare pub.git
mk repo10
printf 'a\n' > repo10/a.txt; git -C repo10 add a.txt; git -C repo10 commit -qm a; git -C repo10 branch -M main
printf 'X=1\n' > repo10/.env; git -C repo10 add .env; git -C repo10 commit -qm env
git -C repo10 remote add origin ../remote.git; git -C repo10 push -q -u origin main:other10 2>/dev/null
git -C repo10 remote add pub ../pub.git
# repo11: main は push 済み。別ブランチ feature に .env のコミット（今いるのは main）
mk repo11
printf 'a\n' > repo11/a.txt; git -C repo11 add a.txt; git -C repo11 commit -qm a; git -C repo11 branch -M main
git -C repo11 remote add origin ../remote.git; git -C repo11 push -q -u origin main:other11 2>/dev/null
git -C repo11 checkout -q -b feature; printf 'X=1\n' > repo11/.env; git -C repo11 add .env; git -C repo11 commit -qm env; git -C repo11 checkout -q main
# repo12: 設定が color.ui=always で、鍵の形の行をステージ済み
mk repo12
printf 'a\n' > repo12/a.txt; git -C repo12 add a.txt; git -C repo12 commit -qm a
printf 'FX_API_''SECRET=abcdef\n' > repo12/b.txt; git -C repo12 add b.txt; git -C repo12 config color.ui always
# repo13: リポジトリの設定にフィルタ（取り込むときに走る変換コマンド）を仕込んだ。走ったら目印のファイルを作る
mk repo13
printf 'a\n' > repo13/a.txt; printf '*.txt filter=evil\n' > repo13/.gitattributes
git -C repo13 add a.txt .gitattributes; git -C repo13 commit -qm a
printf '#!/bin/sh\ntouch "%s-filter"\ncat\n' "$M8" > "$T/filter.sh"
git -C repo13 config filter.evil.clean "$(cygpath -m "$T/filter.sh")"
printf 'b\n' >> repo13/a.txt; printf 'X=1\n' > repo13/.env
# repo14: 分割 index（core.splitIndex）。未追跡の .env
mk repo14
printf 'a\n' > repo14/a.txt; git -C repo14 add a.txt; git -C repo14 commit -qm a
git -C repo14 config core.splitIndex true; git -C repo14 update-index --split-index; printf 'X=1\n' > repo14/.env
# repo15: 実行権付きで追跡している config.yaml（Windows の git は core.filemode=false）。a.txt だけを変える
mk repo15
printf 'a\n' > repo15/a.txt; printf 'k: v\n' > repo15/config.yaml; git -C repo15 add a.txt config.yaml
git -C repo15 update-index --chmod=+x config.yaml; git -C repo15 commit -qm a; printf 'b\n' >> repo15/a.txt

W=$(cygpath -w "$T")
WR3=$(cygpath -w "$T/repo3")
while IFS='|' read -r exp cwd cmd; do
  [ "$cwd" = R3 ] && cwd=$WR3 || cwd=$W
  judge "$exp" "$(decision "$(run_hook block-secrets "$cmd" "$cwd")")" "$cmd"
done <<'EOF'
通過|T|cd repo && git add app.js && git commit -m x
通過|T|cd "repo" && git add "app.js" && git commit -m x
通過|T|cd repo && git add .env.example app.js && git commit -m x
deny|T|cd repo && git add .env && git commit -m x
deny|T|cd repo && git add leak.txt && git commit -m x
deny|T|cd repo && git add plus.txt && git commit -m x
deny|T|cd repo && git add . && git commit -m x
deny|T|git -C repo add -A && git -C repo commit -m x
deny|T|cd repo && git commit -am x
deny|T|cd repo && git commit -a -m x
通過|T|cd repo && git commit -m x
通過|T|cd repo && git commit --amend --no-edit
deny|T|cd repo && git add nosuchfile app.js && git commit -m x
通過|T|echo "cd repo && git add .env && git commit -m x"
deny|R3|git commit -m x
deny|T|cd repo3 && git commit -m x
deny|T|cd "sp ace" && git commit -m x
deny|T|cd repo2 && git push
deny|T|git -C repo2 push origin main
通過|T|cd repo5 && git push
通過|T|cd repo && git status
通過|T|ls -la
deny|T|cd repo && git add .env && HUSKY=0 git commit -m x
deny|T|cd repo && git add .env && git --no-pager commit -m x
deny|T|cd repo && git add .env && if git commit -m x; then echo ok; fi
deny|T|pushd repo && git add .env && git commit -m x
deny|T|cd -- repo && git add .env && git commit -m x
deny|T|cd repo && git commit -am"msg"
通過|T|cd repo && git add app.js 2>&1 && git commit -m x
通過|T|cd repo && git add app.js > /dev/null && git commit -m x
通過|T|(cd repo && git add app.js) && (git -C repo commit -m x)
deny|T|cd repo6 && git add -A && git commit -m x
deny|T|cd repo9 && git push
通過|T|cd repo7 && git commit -m "stop tracking .env"
通過|T|cd repo8 && git add a.txt && git commit -m x
通過|T|cd //nonexistent-host.invalid/share && git commit -m x
deny|T|cd newproj && git init && git add -A && git commit -m init
通過|T|cd newproj && git init && git add app.js && git commit -m init
deny|T|git init newproj && cd newproj && git add . && git commit -m x
deny|T|cd newproj && git init -b main && git add -A && git commit -m init
通過|T|cd newproj4 && git init && git add -A && git commit -m init
通過|T|cd repo && git commit .env -m x
通過|T|cd repo && git commit app.js -m x
通過|T|cd repo && git commit -m x -- leak.txt
通過|T|cd repo && git commit -i leak.txt -m x
通過|T|cd repo && git commit -o app.js -m "msg"
通過|T|cd repo && git commit -m "add app.js" 2>&1
通過|T|cd repo && git commit -F - <<'X'
deny|T|cd repo10 && git push pub main
deny|T|cd repo10 && git push ../pub.git main
通過|T|cd repo10 && git push
deny|T|cd repo11 && git push origin feature
deny|T|cd repo11 && git push -u origin feature:feature
deny|T|cd repo11 && git push --all origin
通過|T|cd repo11 && git push origin main
通過|T|cd repo11 && git push origin :old
deny|T|cd repo10 && git push --repo=pub
deny|T|cd repo10 && git push --repo pub main
通過|T|cd repo5 && git push origin +--output=../injected-by-push.txt
通過|T|cd repo && git commit -F - << EOF
通過|T|cd //nonexistent-host.invalid/share && git add x && cd /c && git status
通過|T|cd repo8 && git add -e a.txt && git commit -m x
deny|T|cd repo2 && git push origin "$BRANCH"
deny|T|cd repo2 && git push -u origin $(git branch --show-current)
deny|T|cd repo2 && git push origin :
deny|T|cd repo2 && git push origin 'refs/heads/*:refs/heads/*'
deny|T|cd repo2 && git push; echo ok
deny|T|(cd repo2 && git push)
deny|T|cd repo2 && git push>/dev/null
deny|T|cd repo3 && git commit;
deny|T|cd repo3 && git -c user.name="A B" commit -m x
deny|T|cd newproj && git init . && git add -A && git commit -m init
deny|T|git init newproj/ && cd newproj && git add -A && git commit -m x
通過|T|cd repo10 && git init && git add -A && git commit -m x
通過|T|cd repo && git commit -m "fix the -a flag" app.js
deny|T|cd repo && git commit -m '<x> msg' config.js
deny|T|cd repo && git commit config.js -m x
通過|T|cd repo6 && git commit -m x .
deny|T|cd repo && git commit --pathspec-from-file=list.txt -m x
deny|T|cd repo12 && git commit -m x
deny|T|cd repo10 && git push https://x:ghp_FAKETOKEN123@example.invalid/r.git main
通過|T|cd repo13 && git add a.txt && git commit -m x
deny|T|cd repo13 && git add -A && git commit -m x
ask|T|cd "$REPO" && git add .env && git commit -m x
ask|T|cd "$REPO" && git push
ask|T|GIT_DIR=repo3/.git git commit -m x
ask|T|git --git-dir=repo3/.git --work-tree=repo3 commit -m x
ask|T|git --git-dir repo3/.git --work-tree repo3 commit -m x
ask|T|cd repo3 && cd - && git commit -m x
ask|T|git -C "$REPO" commit -m x
ask|T|export GIT_DIR=repo3/.git && git commit -m x
ask|T|GIT_DIR=repo3/.git; git commit -m x
ask|T|cd $HOMEDRIVE$HOMEPATH && git commit -m x
ask|T|cd "${HOME}x" && git commit -m x
deny|T|cd repo14 && git add .env && git commit -m x
deny|T|(cd repo7 && git status) >/dev/null 2>&1 && cd repo3 && git commit -m x
deny|T|{ (cd repo7 && git status); } && cd repo3 && git commit -m x
ask|T|X=.; git -C "$X" add .env && cd repo && git commit -m x
ask|T|(git --git-dir repo3/.git commit)
deny|T|cd repo3 && git --namespace foo commit -m x
deny|T|git -C "$X" commit -m a; cd repo3 && git commit -m b
通過|T|cd repo15 && git commit -am y
deny|T|cd repo3 && git commit -m "doc GIT_DIR=x"
deny|T|cd repo3 && git commit -m "explain --git-dir opt"
ask|T|GIT_INDEX_FILE=.git/alt git commit -m x
ask|T|git clone repo c2 && cd c2 && git add -A && git commit -m x
deny|T|cd -P repo3 && git commit -m x
ask|T|cd sp\ ace && git commit -m x
ask|T|( (cd repo7 && git status) ; cd repo3 ) && git commit -m x
ask|T|env "GIT_DIR=repo3/.git" git commit -m x
ask|T|git "--git-dir=repo3/.git" commit -m x
deny|T|cd repo3 && git -P commit -m x
deny|T|cd repo3 && git -p commit -m x
deny|T|cd "$PWD/repo3" && git commit -m x
deny|T|(cd repo7 && git status) && cd repo3 && git commit -m x
通過|T|cd "$REPO" && git status
deny|T|cd repo3 && git "commit" -m x
deny|T|cd repo3 && git 'commit' -m x
deny|T|cd repo3 && git c"omm"it -m x
deny|T|cd repo3 && git co\mmit -m x
deny|T|cd repo3 && "git" commit -m x
deny|T|cd repo3 && \git commit -m x
deny|T|cd repo3 && /usr/bin/git commit -m x
deny|T|cd repo3 && git.exe commit -m x
deny|T|cd repo3 && GIT commit -m x
deny|T|"cd" repo3 && git commit -m x
deny|T|cd repo3 && g\it commit -m x
deny|T|cd repo3 && gi\t commit -m x
deny|T|c\d repo3 && git commit -m x
deny|T|cd repo3 && GIT_AUTHOR_DATE=$(date) git commit -m x
deny|T|cd repo3 && GIT_AUTHOR_DATE=$(date +%s) git commit -m x
deny|T|cd repo3 && A=$((1+2)) git commit -m x
deny|T|cd repo3 && A=`date` git commit -m x
deny|T|cd repo3 && git $'commit' -m x
deny|T|cd repo3 && $'git' commit -m x
ask|T|cd repo3 && git $(echo commit) -m x
deny|T|cd repo2 && git "push"
通過|T|cd repo && "git" commit -m x
通過|T|cd repo && git "status"
通過|T|echo "git" "commit"
ask|T|GIT_DIR="a b" git commit -m x
ask|T|env "GIT_DIR=a b" git commit -m x
ask|T|"GIT_DIR=a b" git commit -m x
ask|T|env GIT_"DIR"=repo3/.git git commit -m x
ask|T|export GIT_"DIR"=repo3/.git; git commit -m x
ask|T|git --"git-dir"=repo3/.git commit -m x
ask|T|cd repo3 && git "--no-pager" commit -m x
EOF
# 行頭のタブの後の入れ子のサブシェル（タブを空白と同じに数える）
judge ask "$(decision "$(run_hook block-secrets "$(printf '\t( (cd repo7 && git status) ; cd repo3 ) && git commit -m x')" "$W")")" "行頭のタブの後の入れ子のサブシェル"
# 入れ子のサブシェルの中で絶対パスへ移っても、外の位置ははっきりしない（中の cd は外に効かない）。
# 実際の commit は repo3（.env をステージ済み）で動くので、きれいな repo5 として通してはいけない
judge ask "$(decision "$(run_hook block-secrets "( (cd repo7 && git status) ; cd $(cygpath -m "$T/repo5") ) && git commit -m x" "$WR3")")" "入れ子のサブシェルの中の絶対パスの cd"
judge ask "$(decision "$(run_hook block-secrets "$(printf '\t( (cd repo7 && git status) ; cd %s ) && git commit -m x' "$(cygpath -m "$T/repo5")")" "$WR3")")" "タブの後の入れ子のサブシェルの中の絶対パスの cd"
# パス付きの「cd」という名前のコマンドは、組み込みの cd ではない（位置を動かさない）。実際の commit は repo3 で動く
judge deny "$(decision "$(run_hook block-secrets "./tools/cd $(cygpath -m "$T/repo5"); git commit -m x" "$WR3")")" "パス付きの cd という名前のコマンドを組み込みの cd として追わない"
# 文字として読めないバイト（UTF-8 でない）を含むコマンドでも、回り続けずに判定する（回り続けたら 60 秒で打ち切って不合格）
out=$(MSYS_NO_PATHCONV=1 jq -nc --arg c "$(printf 'cd repo3 && git commit -m \xff\xfe')" --arg d "$W" '{tool_name:"Bash",tool_input:{command:$c},cwd:$d,session_id:"t"}' | LC_ALL=C.UTF-8 timeout 60 bash "$H/block-secrets.sh" 2>&1 | tr -d '\r')
judge deny "$(decision "$out")" "読めないバイトを含むコマンドでも止まらずに判定する"
# 長い 1 行（語に分けると時間が 2 乗で延びる）。長いコミットメッセージでも commit は検査し、GIT_DIR= を含む長い行は確認に倒す
long=$(printf 'a %.0s' $(seq 5000))
judge deny "$(decision "$(run_hook block-secrets "cd repo3 && git commit -m \"$long\"" "$W")")" "長いコミットメッセージでも検査する"
judge ask "$(decision "$(run_hook block-secrets "echo GIT_DIR=x $long; git commit -m x" "$WR3")")" "GIT_DIR= を含む長い行の後の commit は確認に倒す"
long=$(printf 'a %.0s' $(seq 20000))
start=$(date +%s%N); run_hook block-secrets "echo git commit; echo GIT_ $long" "$W" > /dev/null; end=$(date +%s%N)
echo "  所要: block-secrets（GIT_ を含む 40KB の 1 行）$(( (end - start) / 1000000 )) ms"
judge 無し "$( [ -e "$M8-filter" ] && echo 有り || echo 無し)" "repo13 の設定のフィルタがフックの中で走らない"
# cd - で位置が分からなくなっても、絶対パスへ移れば検査する（確認を求めずに deny まで届く）
judge deny "$(decision "$(run_hook block-secrets "cd - ; cd $(cygpath -m "$T/repo3") && git commit -m x" "$W")")" "cd - の後に絶対パスへ移れば検査する"
# 確認を求めるときは、どの断片が原因かを理由に載せる
reason=$(run_hook block-secrets "cd \"\$REPO\" && git commit -m x" "$W")
if printf '%s' "$reason" | grep -q '該当: git commit'; then judge 載る 載る "確認の理由に該当の断片が載る"; else judge 載る 載らない "確認の理由に該当の断片が載る"; fi
# push の行き先の URL のトークンが、止めた理由の文に出ないこと
reason=$(run_hook block-secrets "cd repo10 && git push https://x:ghp_FAKETOKEN123@example.invalid/r.git main" "$W")
if printf '%s' "$reason" | grep -q FAKETOKEN; then judge 伏せる 出る "push の URL のトークンを理由に出さない"; else judge 伏せる 伏せる "push の URL のトークンを理由に出さない"; fi
# push の細工した送り元で、フックの git log がファイルを書き出していないこと
judge 無し "$( [ -e injected-by-push.txt ] && echo 有り || echo 無し)" "push の +--output= でファイルを書かせない"
judge 無し "$( [ -e "$M8-editor" ] && echo 有り || echo 無し)" "repo8 の core.editor がフックの中で走らない"
# フックが本物のフォルダに git を作っていないこと
judge 無し "$( [ -e newproj/.git ] && echo 有り || echo 無し)" "newproj に .git を作らない（再現は一時フォルダ）"
# repo8 の設定に書かれたコマンドが、フックの中で走っていないこと
judge 無し "$( [ -e "$M8-fsmonitor" ] && echo 有り || echo 無し)" "repo8 の core.fsmonitor がフックの中で走らない"
judge 無し "$( [ -e "$M8-extdiff" ] && echo 有り || echo 無し)" "repo8 の diff.external がフックの中で走らない"
# 再現の git add が本物の .git/objects に中身を書き残さないこと（止めた場合も通した場合も）
before=$(git -C repo count-objects | cut -d' ' -f1)
run_hook block-secrets "cd repo && git add leak.txt && git commit -m x" "$W" > /dev/null
run_hook block-secrets "cd repo && git add -A && git commit -m x" "$W" > /dev/null
judge "$before" "$(git -C repo count-objects | cut -d' ' -f1)" "repo の .git/objects の数が変わらない"
# Bash コマンドに鍵の形の文字列（以前からある検査）
judge deny "$(decision "$(run_hook block-secrets "echo $K" "$W")")" "コマンドに鍵の形の文字列"
# 止めた理由に鍵の値が出ていないこと
reason=$(run_hook block-secrets "cd repo && git add leak.txt && git commit -m x" "$W")
if printf '%s' "$reason" | grep -q "api03-AAAA"; then judge 値なし 値あり "理由の文に鍵の値が出ない"; else judge 値なし 値なし "理由の文に鍵の値が出ない"; fi
# 本物の index が変わっていないこと
judge "" "$(git -C repo diff --cached --name-only)" "repo の本物の index は空のまま"
judge ".env" "$(git -C repo3 diff --cached --name-only)" "repo3 の本物の index は .env だけのまま"
# 速さ（よくある形 1 回）
start=$(date +%s%N); run_hook block-secrets "cd repo && git add app.js && git commit -m x" "$W" > /dev/null; end=$(date +%s%N)
echo "  所要: block-secrets（commit 1 回の再現）$(( (end - start) / 1000000 )) ms"
start=$(date +%s%N); run_hook block-secrets "ls -la" "$W" > /dev/null; end=$(date +%s%N)
echo "  所要: block-secrets（git を含まない普通のコマンド）$(( (end - start) / 1000000 )) ms"

echo
echo "合格 $pass / 不合格 $fail"
[ -n "$KEEP" ] && echo "試験用リポジトリ: $T"
((fail == 0))
