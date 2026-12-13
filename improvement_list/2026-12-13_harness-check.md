# 2026-12-13 ハーネス点検（修正なし・調査のみ）

## 対象

- `settings.json`（権限・フック登録・モデル設定）
- `hooks/` の 14 本、`scripts/` の定期実行 3 本
- `~/.claude.json` の MCP 登録、`projects/`（会話記録）、`bash-command-log.txt`
- GitHub の `OndaMasashi/.claude`（公開リポジトリ）の追跡ファイルと全履歴

## 調査内容と結果

判定は試験入力・実記録・実際のツール呼び出しで行った。文書だけに基づく項目はその旨を書く。

### 問題あり

1. **C ドライブの空きが 17GB（使用率 97%）**。`projects/` が 15GB で、そのうち `c--work-lite-movie-creator` が 12.8GB。1 セッションの記録が最大 1.0GB ある。`cleanupPeriodDays` は未設定（既定値）で、最古の記録は 2026-11-01。
2. **コミット時のフック 2 本が、実際のコミットの 64% で動いていない**。`post-commit-simplify.sh`（/refine の誘導）と `block-secrets.sh`（ステージした .env・秘密の検査）は、コマンドが `git commit` で始まるときだけ動く。`bash-command-log.txt` の 2026-07-22 以降の実コミット 701 件のうち、該当は 249 件（36%）。残り 452 件は `cd ... && git add ... && git commit` の形で素通り。`block-secrets.sh` は検査を `cd` 先ではなくセッションの作業フォルダで行うので、先頭一致に直すだけでは足りない。
3. **`plan-brainstorm.sh` の文面は、公式文書上 Claude に届かない**。PreToolUse で exit 0 のただの文字出力は、文書の「Claude に届くイベント」（UserPromptSubmit・UserPromptExpansion・SessionStart・PostModelSwitch）に入っていない。届く方法は `hookSpecificOutput.additionalContext`（PreToolUse で公式に対応）。EnterPlanMode でこのフックが発火するかは未実測。
4. **削除ガードの抜け道**（試験入力で確認）。`block-rm.sh` は文字列 `rm -rf` しか見ないため、`rm -fr`・`rm -r -f`・`rm -Rf`・`rm --recursive --force` が通る。逆に `echo` の中の文字列でも止まる。`block-ps-destructive.sh` は `Remove-Item X -r` と `-rec`（`-Recurse` の省略形）が通る。`defaultMode: auto` の自動判定が別にあるので、この層は二重の守り。
5. **未コミットの変更が 12 ファイル、2026-11-04 頃から約 5 週間**。`scripts/dependabot-weekly.sh` は未追跡の `scripts/lib/dependabot-lockfile.jq` を必須にしたので、片方だけコミットすると clone 先で週次ジョブが止まる。lockfile 照合・MCP の置き場所・Web 操作の手段選びの 3 件は improvement_list に記録が無い。リポジトリは公開なので、CLAUDE.md の差分（顧客・案件のフォルダ名、Google 広告の鍵が `~/.claude.json` にあること）もコミットすると公開される。
6. **`.gitignore` に無い実行時ファイル**。`session-env/`・`state/`・`plugins/data/`・`plugins/store/`・`plugins/synced/`・`policy-limits*.json`・`remote-settings*`・`.last-update-result.json`・`.bak` 13 個・`CLAUDE - コピー (3).md`。公開リポジトリで `git add -A` をすると載る。

### 軽微

7. `bash-command-log.txt` が 108MB・130 万行で、切り替え（ローテーション）が無い。伏せ字はセッションキー形式・`FX_*`・Base32 の 3 種だけで、GitHub のトークンや Google の API キーはそのまま残る（ローカルのみ・git 対象外）。
8. `notify.sh` は BurntToast が未インストールのため、デスクトップ通知が一度も出ていない。
9. `block-secrets.sh` はトップレベルの `decision: "block"` を使う。文書では非推奨（今は有効。実際にコマンドが止まることを確認）。
10. `settings.json` の deny のうち `/c/Users/...` 形式の 6 行は、文書上 `~/.claude` 起点の相対パス扱いで効いていない。`c:/Users/...` 形式で禁止は効いている（実測）が、この書き方は文書に無い。文書どおりなら `//c/Users/...`。
11. グローバル `CLAUDE.md` が 30.5KB（2026-08-30 の整理時 26.8KB から +14%）。毎セッション読み込まれる。

### 正常（確認済み）

- 定期実行 3 本: ClaudeMemoryBackup（12/13）・DependabotWeekly（12/12）・UpdateTechVersions（12/13）とも結果 0
- settings.json・CLAUDE.md の編集禁止と .env の読み取り禁止が効く（実際に拒否された）
- Bash に鍵の形の文字列を書くと `block-secrets.sh` が止める（実際に拒否された）
- `git worktree remove` のガードは `cd ... &&` の後ろでも止める
- MCP: 60 プロセス・取り残し 0・合計約 270MB（12/06 の整理前は約 50 個・約 1.2GB）
- Antigravity の `global.md` に 12 月の追記（MCP の置き場所・Web 操作）が反映済み
- 公開リポジトリの現在のファイルと全履歴に本物の鍵は無い（一致 5 件はすべて検出用の正規表現と説明文）
- 7 月の負債のうち解消: `.gitattributes`（LF 固定）追加、`plans/` 121 件→4 件、`skills-catalog.md` の記載漏れ 0 件、`/cp` と `/commit` の署名行を統一

### 7 月の宿題（Phase 1.5 実測）

/refine の起動回数（skills の usage.log）はコミット 1 件あたり 0.13 回（07-22 より前: 253 回 / 1,946 件）から 0.81 回（以降: 570 回 / 701 件）に増えた。ただしフックが届いたのはコミットの 36% だけなので、増加の主因は CLAUDE.md の規則と見る方が筋が通る（HYPOTHESIS）。事前登録した反証条件は `plans/fancy-riding-brooks.md` にあったが、`plans/` の掃除で消えたため照合できない。事前登録は improvement_list 側に書く。

## 理由

前回の棚卸し（2026-07-22）から約 5 か月たち、未コミットの変更とディスク残量の警告が出ていたため。

## 残作業

ROADMAP.md の未対応タスクに転記した。
