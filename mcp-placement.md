# MCP の置き場所と登録の手順

MCP を足す・登録するとき、または Vercel のプロジェクトで Vercel の MCP の道具が見当たらないときに読む（CLAUDE.md から参照）。

- **全体（user スコープ）に置く MCP は notebooklm と reverve-rag だけ**（2026-12-06。セッションを 1 つ開くたびに全体の MCP が 1 組ずつ起動し、Claude Code 4 つと Antigravity 2 つで MCP のプロセスが約 50 個・約 1.2GB になったため）
- **reverve-hp（HP の GA4・Search Console・Google 広告）は reverve-HP・reverve営業管理・reverve_RAG_DB・anything の 4 フォルダだけに local スコープで登録している**。同じフォルダでも Antigravity から開くと `c:/work/…`、ターミナルから開くと `C:/work/…` という別の登録になるので、両方に入れてある。ほかのフォルダで要るときは本人に知らせてから足す。設定に Google 広告の鍵が入っているので、値を画面に出さず、node で `~/.claude.json` の既存の登録を読んで `claude mcp add-json reverve-hp <JSON> -s local` に渡す
- **chrome-devtools は全体に置かない**（ブラウザの操作は Claude in Chrome で足りる）。要るときだけ、そのフォルダで `claude mcp add chrome-devtools -s local -- node C:/Users/Masashi.Onda/AppData/Roaming/npm/node_modules/chrome-devtools-mcp/build/src/bin/chrome-devtools-mcp.js`
- **Vercel の MCP は全体（user スコープ）に置かず、使うプロジェクトだけに local スコープで登録している**（2026-11-21。名前 約 230 個が全プロジェクトに載るのを避けるため）
- Vercel にデプロイするプロジェクトで Vercel の MCP の道具が一覧に無ければ、本人に知らせてから `claude mcp add --transport http --scope local vercel https://mcp.vercel.com` をそのプロジェクトのフォルダで実行する（その後 `/mcp` で認証）。`.vercel/` か `vercel.json` があれば Vercel のプロジェクト
