# 2026-12-14 必要なときに読む手引きを `guides/` にまとめる

## 対象

- `guides/` を新しく作り、`git mv` で 5 ファイルを移した（履歴はつながる）: `plan-mode-guide.md`・`mcp-placement.md`・`orchestration-guide.md`・`ng-words-ja.md`・`model-dev-playbook.md`
- 参照の書き換え:
  - `CLAUDE.md`（PowerShell で写した）
  - `~/.agent/global.md`（Antigravity）
  - `hooks/plan-brainstorm.sh`（計画モードのフック）
  - `hooks/ja-writing-guard.sh`（作文の依頼を見つけるフック）
  - `guides/plan-mode-guide.md` の中の参照
- 変更前の控えは `backups/claude-md-20261213-guides/`
- コミットの分け方の誤り:
  - 5 ファイルの移動そのものは、1 つ前のフックの修正のコミット（fa31598）に入った。`git mv` で移動を予約したあと、そのコミットでファイルを指定せずに `git commit` したため。
  - 参照の書き換えは、このコミット（49dac5a）に入っている。fa31598 だけを取り出すと、参照が古いパスのままになる。
  - 公開リポジトリの履歴の書き換えはしない（最新の状態は正しい）

## 変更内容

- `~/.claude/<名前>.md` を `~/.claude/guides/<名前>.md` に置き換えた（13 行）。global.md の参照ファイルの一覧の文は、手で書き直した。
- 移さなかったもの:
  - `tech-versions.md`: `@` で毎回読み込む表で、週次の更新スクリプトがこの場所に書き出す
  - `skills-catalog.md`: skills-main の運用ルールが、Antigravity 側の同名ファイルと対で保守すると決めている

## 理由

本人の提案。`~/.claude` の直下には設定・履歴・キャッシュ・実行時のファイルが 60 個以上並び、「Claude が場面に応じて読む手引き」がどれか見分けにくかった。手引きを 1 か所にまとめ、追加と見直しを楽にする。どの手引きをいつ読むかの一覧は CLAUDE.md の表 1 つに保ち、フォルダの中に説明書きは置かない（一覧を二重に持たない）。

## 確かめたこと

- 古いパスの参照は 0 件（CLAUDE.md・global.md・フック・手引き・コマンド・エージェント定義・README）。新しいパスの参照先 5 つは、すべて実在する
- CLAUDE.md は写しと一致し、BOM なし・CR なし
- フック 2 本は新しい場所の手引きを渡す（計画モードの手順 1,247 字、作文の案内は `~/.claude/guides/ng-words-ja.md`）
- 実際の Claude（`claude -p --model opus`、無人の起動、各 1 回）が、新しい場所の手引きを読みに行った:
  - MCP の問い → `guides\mcp-placement.md` を読み、「全体への登録はおすすめしない」と答えた
  - 新規アプリの問い → `guides\plan-mode-guide.md` を読んだ
  - 作文の依頼 → `guides\ng-words-ja.md` を読んでから書いた
