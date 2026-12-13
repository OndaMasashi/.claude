# Dependabot アラートが「GitHub の表示が古いだけ（lockfile では修正済み）」かを判定する jq の部品。
# 週次メール（../dependabot-weekly.sh）と起動時フック（../../hooks/dependabot-alerts.sh）が共有する。
# 使い方: jq -L <このフォルダ> 'include "dependabot-lockfile"; ...'
#
# 背景: 依存グラフ（GitHub が lockfile から作るパッケージ一覧）が更新されず古い版のまま残ると、
# 修正済みの依存にアラートが残り、新しいアラートまで作られる。アラートの API はインストール済みの版を
# 返さないため、既定ブランチの package-lock.json を直接読んで照合する。
# 迷ったら修正済みに倒さない: 読めない版・範囲、見つからないパッケージは "undetermined" にする。

# 版の並び順の鍵。jq の配列比較がそのまま semver の順序になるように組む:
#   [[major, minor, patch], プレリリースなし→[1] / あり→[0, [識別子...]]]
# 識別子は数値なら数値にする（jq は数値 < 文字列、短い配列 < 長い配列で、semver の規則と一致する）。
# ビルドメタデータ（+以降）は順序に関わらないので鍵には入れない。
# semver として厳密に読めなければ null（文字列でない、64 字を超える、+以降に semver で使えない文字がある）。
# stale と判定された版はここを通ったものだけなので、lockfile に仕込んだ任意の文がメール用の JSON に入らない
def vkey:
  if type == "string" and length <= 64 then
    first(capture("^v?(?<core>[0-9]+\\.[0-9]+\\.[0-9]+)(-(?<pre>[0-9A-Za-z.-]+))?(\\+[0-9A-Za-z.-]+)?$")
      | [(.core | split(".") | map(tonumber)),
         (if .pre then [0, (.pre | split(".") | map(if test("^[0-9]+$") then tonumber else . end))] else [1] end)])
    // null
  else null end;

# 版 $v が GitHub の vulnerable_version_range（例: ">= 16.0.0, < 16.2.11"、"<= 3.0.3"、"= 1.2.3"）に入るか。
# 条件はカンマ区切りの AND。読めない条件が1つでもあれば null（判定不能）
def in_range($range; $v):
  ($v | vkey) as $k
  | [$range | split(",")[] | gsub("^\\s+|\\s+$"; "")
     | first(capture("^(?<op>>=|<=|>|<|=)?\\s*(?<ver>[^\\s]+)$") | {op: (.op // "="), k: (.ver | vkey)}) // null]
    as $conds
  | if $k == null or ($conds | length) == 0 or any($conds[]; . == null or .k == null) then null
    else all($conds[];
      if .op == ">=" then $k >= .k
      elif .op == ">" then $k > .k
      elif .op == "<=" then $k <= .k
      elif .op == "<" then $k < .k
      else $k == .k end)
    end;

# package-lock.json（入力）→ {パッケージ名: [lockfile にある版...]}。
# lockfileVersion 2 / 3 は packages の "node_modules/..." キーを読む（入れ子の node_modules/a/node_modules/b も
# 別の版として拾う）。別名（npm:実名@版）は name 欄の実名で数える。workspace へのリンクは版が無いので除く。
# lockfileVersion 1 は dependencies を再帰で読む
def lock_versions:
  def v1: to_entries[] | {name: .key, v: .value.version}, (.value.dependencies // {} | v1);
  [ if .packages then
      .packages | to_entries[] | select(.key | test("(^|/)node_modules/"))
      | {name: (.value.name // (.key | sub("^.*node_modules/"; ""))), v: .value.version}
    else
      .dependencies // {} | v1
    end
    | select(.v != null)
    # v1 の別名は版欄が "npm:実名@版" になる。文字列でない版も捨てずに残し、judge で読めない版として扱う
    | if (.v | type) == "string" and (.v | startswith("npm:"))
      then (.v[4:] | capture("^(?<n>@?[^@]+)@(?<v>.+)$")) as $a | {name: $a.n, v: $a.v}
      else . end ]
  | group_by(.name) | map({key: .[0].name, value: (map(.v) | unique)}) | from_entries;

# アラート（入力）の manifest が package-lock.json か。週次で lockfile を取りに行く対象の選別と judge で共有する
def is_package_lock: (.manifest // "" | split("/") | last) == "package-lock.json";

# アラート1件（入力: {eco, manifest, pkg, range, ...}）の判定。$locks = {manifest のパス: lock_versions の結果}。
# $locks に無い（または null の）manifest は、lockfile を取得・解析できなかったものとして扱う。
# 出力はアラートに status と根拠を足したもの:
#   status: "stale"（lockfile の版がすべて脆弱な範囲の外 = 表示が古いだけ）/ "vulnerable" / "undetermined"
#   undetermined のときは reason（固定の文言）
def judge($locks):
  def undetermined($reason): . + {status: "undetermined", reason: $reason};
  . as $a
  | if $a.eco != "npm" then undetermined("npm 以外の依存")
    elif is_package_lock | not then undetermined("manifest が package-lock.json でない")
    elif ($locks[$a.manifest] // null) == null then undetermined("lockfile を取得・解析できない")
    else ($locks[$a.manifest][$a.pkg] // []) as $vs
      | if ($vs | length) == 0 then undetermined("lockfile にパッケージが見つからない")
        else [$vs[] | in_range($a.range // ""; .)] as $hits
          | . + {lockfile_versions: $vs}
          | if any($hits[]; . == null) then undetermined("版または脆弱な範囲を読めない")
            elif any($hits[]; . == true) then . + {status: "vulnerable"}
            else . + {status: "stale"} end
        end
    end;

# 依存グラフ（SBOM、入力）→ {パッケージ名: [版...]}。npm の部品だけ。
# 版はメール用の JSON に入るため、版に使える文字（英数字と . + -）の 64 字以内だけを残す。
# 根拠の欄にだけ使う値なので、外しても判定（status）は変わらない
def sbom_versions:
  [.sbom.packages[]
   | select(any(.externalRefs[]?; (.referenceLocator // "") | startswith("pkg:npm/")))
   | {name, v: .versionInfo}
   | select((.v | type) == "string" and (.v | test("^[0-9A-Za-z.+-]{1,64}$")))]
  | group_by(.name) | map({key: .[0].name, value: (map(.v) | unique)}) | from_entries;
