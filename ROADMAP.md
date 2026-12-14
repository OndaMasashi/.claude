# ROADMAP

このプロジェクトの恒久的な「今後のタスク一覧」。控えているタスクが**埋もれないこと**を最優先に運用する。運用ルールは [CLAUDE.md](CLAUDE.md) の「ROADMAP の運用」を参照。

- 未対応/予定タスクは「未対応タスク」に常に保ち、深刻度・概要・該当箇所・（あれば）根拠リンクを簡潔に記す（本文の詳細は書かない）。
- 完了したら詳細は `improvement_list/` に記録し、ここからは**リンクのみ**を張って「完了タスク」へ移す。

深刻度: 🔴 高 / 🟡 中 / 🔵 低

## 未対応タスク

> 新たな TODO・監査指摘・将来機能が出たらここへ追記して埋もれを防ぐ。

| 深刻度 | 概要 | 該当箇所 | 根拠ドキュメント |
| :--- | :--- | :--- | :--- |
| 🔴 高 | C ドライブの空き 41GB・使用 92%（2026-12-14 夜。同日の昼は 12.3GB、前日は 17GB。増えた理由は未確認）。会話記録 `projects/` が 15GB（lite-movie-creator だけで 13GB、1 件最大 1.0GB）。本人の判断で会話記録はそのまま（2026-12-13・12-14）。空きが減り続けて書き込みが失敗しだしたら再判断 | `projects/`, `settings.json` | [improvement_list/2026-12-13_harness-check.md](improvement_list/2026-12-13_harness-check.md) |
| 🟡 中 | 秘密情報の検査が、Claude がふだん書きうる 2 つの形を素通りする（2026-12-14 のセキュリティレビューで実測。直す前の版でも同じ）: 行の継ぎ（`git -C <dir> \` で改行して `commit`）、単独の `&` の後ろ（`npm run dev & git commit`）。直すかは本人判断 | `hooks/block-secrets.sh` | [improvement_list/2026-12-14_quoted-git-forms.md](improvement_list/2026-12-14_quoted-git-forms.md) |
| 🔵 低 | 秘密情報の検査・削除ガードの細部: `bash -c "git ..."`・設定だけで変えた push の行き先・同じコマンドの git reset は見ない／`nice`・`env -i`・`env -u`・`sudo -u`・`xargs`・`command -p`・`time -p`・`timeout -s`・`eval` を前に付けた git、`>/dev/null git commit`、`$'\x67it'`、`GIT_DIR+=`、値に入れ子の `$( )` を持つ VAR=（`X=$(a $(b)) git commit`）、git の別名（`git -c alias.ci=commit ci`）は素通り（2026-12-14 に実測。`$'\x67it'` と入れ子の `$( )` は push 後のプラグインの自動レビューでも指摘。案: コマンド名やサブコマンドに `$'...\...'` があるとき、前の語を外した後が `)` で始まるときは、読めない形として確認に倒す）／全体の指定を引用符で囲んだ形（`git "--no-pager" commit`）は止めずに確認を求める／引用符や heredoc の中の区切りで多めに反応する／`rm -r $(..) -f` と変数の `-f` は見ない／検査の前の rev-parse 等が cd 先の .git/config の include（共有フォルダのパス）を読みうる（未実測）／コマンド置換の中の cd が外へ漏れる | `hooks/block-secrets.sh`, `hooks/git-command-common.sh`, `hooks/block-rm.sh` | [improvement_list/2026-12-14_quoted-git-forms.md](improvement_list/2026-12-14_quoted-git-forms.md) |
| 🔵 低 | settings.json の書き換え禁止の行は `c:/Users/...` と `/c/Users/...` の 2 通りの書き方だけ。大文字の `C:` や短い名前（`MASASH~1.OND`）で書いたパスでも禁止が効くかは未確認（2026-12-14 のプラグインの自動レビューの指摘）。また、範囲の指定なしの `Edit`・`Write` の許可と自動モードのため、`~/.claude` で開いたセッションでは安全フックを確認なしで書き換えられる | `settings.json` の permissions | [improvement_list/2026-12-14_settings-additional-dirs.md](improvement_list/2026-12-14_settings-additional-dirs.md) |
| 🔵 低 | 確認なしで使える許可に `publish_files`（ファイルを Artifact として公開）と、Claude in Chrome での X（x.com）・Google ドライブ（drive.google.com。2026-12-14 追加）の操作がある（プラグインの自動レビューの指摘）。ドライブは共有の変更や削除も確認なしでできる。案: 常設の許可を外し、ドライブは Google ドライブのコネクタ（MCP）を使う。残すかは本人判断 | `settings.json` の permissions.allow | — |
| 🔵 低 | コマンド記録 108MB・切り替え無し・伏せ字 3 種のみ／通知モジュール未導入で通知が出ない／settings.json の deny の `Write(...)` 6 行は判定に使われない（Claude Code の警告。`Edit(...)` 行が全部の書き換えを覆うので実害なし） | `hooks/log-bash.sh`, `hooks/notify.sh`, `settings.json` | [improvement_list/2026-12-13_harness-check.md](improvement_list/2026-12-13_harness-check.md) |
| 🟡 中 | memory 退避先の GitHub に、トークン入りの消した commit が SHA 指定で残っている。元のプロジェクトのリポジトリ履歴にも同じトークンがある（作り直すか、リポジトリを作り直すかは本人判断） | 退避先リポジトリ／元プロジェクトのリポジトリ | [improvement_list/2026-10-27_memory-backup.md](improvement_list/2026-10-27_memory-backup.md) |
| 🔵 低 | memory 退避スクリプトの様子見の指摘7件（大幅な減少で止まらない、1件の秘密で全体が止まる、同時実行への備えなし など） | `scripts/memory-backup.sh`, `hooks/dependabot-alerts.sh` | [improvement_list/2026-10-27_memory-backup.md](improvement_list/2026-10-27_memory-backup.md) |
<!-- 例: | 🔴 高 | API キーがログに出力される | src/api/client.ts | improvement_list/2026-06-11_security-audit.md -->

## 完了タスク

> 完了タスクをここへ移し、`improvement_list/` の記録へリンクする。

| 完了日 | 概要 | 記録 |
| :--- | :--- | :--- |
| 2026-12-14 | 作業フォルダの一覧から `~/.claude` を外す（どのプロジェクトのセッションからも安全フックを確認なしで書き換えられる状態だった。本人の指示で PowerShell から反映） | [improvement_list/2026-12-14_settings-additional-dirs.md](improvement_list/2026-12-14_settings-additional-dirs.md) |
| 2026-12-14 | 秘密情報の検査が、引用符や `\` で崩した git の形（`git "commit"`、`"git" commit`、`GIT commit`、`GIT_DIR="a b"`、`GIT_"DIR"=x`）と、タブの後や絶対パスの cd を含む入れ子のサブシェルを拾う。試験台本（252 件）を `hooks/tests/` に残す。README の「リポジトリの性質」を公開に合わせる | [improvement_list/2026-12-14_quoted-git-forms.md](improvement_list/2026-12-14_quoted-git-forms.md) |
| 2026-12-14 | 見送り（本人判断）: PowerShell ツールで打った git commit / push に秘密情報の検査は作らない（block-secrets.sh は Bash ツールだけに効く） | [improvement_list/2026-12-14_quoted-git-forms.md](improvement_list/2026-12-14_quoted-git-forms.md) |
| 2026-12-14 | 必要なときに読む手引き 5 つを `guides/` にまとめ、CLAUDE.md・global.md・フック 2 本の参照を書き換え | [improvement_list/2026-12-14_guides-folder.md](improvement_list/2026-12-14_guides-folder.md) |
| 2026-12-14 | 秘密情報の検査の入口を緩め、入れ子のサブシェル・引用符で隠した行き先の指定・1 文字の全体指定を拾う（5 回目の修正） | [improvement_list/2026-12-13_fix-hook-gaps.md](improvement_list/2026-12-13_fix-hook-gaps.md) |
| 2026-12-13 | コミット時のフック 2 本が実コミットの 64% で動かなかった件、計画モードの誘導が届かない件、削除ガードの抜け道（Bash 側。PowerShell 側は本人判断で対象外）、`.gitignore` の追加。秘密情報の検査が見ていなかった形（同じコマンドの git init、`git commit <path>`、上流以外への push）も追加で対応 | [improvement_list/2026-12-13_fix-hook-gaps.md](improvement_list/2026-12-13_fix-hook-gaps.md) |
| 2026-12-13 | 秘密情報の検査の残り 2 件（許可前のフィルタ実行・検査先を特定できないときの素通り）。設定を読まない一時の git で再現し、特定できない形は確認を求める | [improvement_list/2026-12-13_fix-hook-gaps.md](improvement_list/2026-12-13_fix-hook-gaps.md) |
| 2026-12-13 | グローバル CLAUDE.md を 200 行未満に整理（242 → 153 行。計画モードの手順と MCP の登録手順を別ファイルへ、計画モードの手順はフックで渡す）。global.md にも同等の変更 | [improvement_list/2026-12-13_claude-md-slim.md](improvement_list/2026-12-13_claude-md-slim.md) |
| 2026-12-13 | 約 6 週間分の未コミット（11/04〜）を中身ごとに 6 つのコミットに分けて公開リポジトリへ push（本人承認） | git の履歴（Dependabot・CLAUDE.md と設定・tech-versions・プラグイン・フック修正） |
| 2026-12-13 | tech-versions の Node.js・Python の行が 10 月で止まっていた件（世代の変化に追従する取り方へ） | [improvement_list/2026-12-13_tech-versions-generation.md](improvement_list/2026-12-13_tech-versions-generation.md) |
| 2026-12-13 | ハーネス点検（調査のみ） | [improvement_list/2026-12-13_harness-check.md](improvement_list/2026-12-13_harness-check.md) |
| 2026-10-27 | 各プロジェクトの memory を非公開リポジトリへ毎日退避する仕組みを追加 | [improvement_list/2026-10-27_memory-backup.md](improvement_list/2026-10-27_memory-backup.md) |
| 2026-10-27 | 週次 Dependabot メールの無人 Claude から Bash 等の道具を外した | [improvement_list/2026-10-27_dependabot-weekly-restrict-tools.md](improvement_list/2026-10-27_dependabot-weekly-restrict-tools.md) |
<!-- 例: | 2026-06-11 | セキュリティ監査の指摘対応 | improvement_list/2026-06-11_security-audit.md -->
