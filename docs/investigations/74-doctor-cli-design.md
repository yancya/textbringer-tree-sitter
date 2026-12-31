# #74 `doctor` CLI サブコマンドの設計と PR #84 の残課題

- 対象: [#74](https://github.com/yancya/textbringer-tree-sitter/issues/74)（ロードマップ [#72](https://github.com/yancya/textbringer-tree-sitter/issues/72) 由来）、[PR #84](https://github.com/yancya/textbringer-tree-sitter/pull/84)
- 比較した版: `main` の `2eb4c04`（v3.0.0）、PR #84 の `00eaa4e`
- 確認日: 2026-12-31
- 性質: 設計と判断材料の整理。`doctor` の実装、PR #84 への push、マージはしていない。

コードの参照はファイル名とメソッド名で示す。
行番号は `main` と PR #84 でずれるため使わない。

## 結論

PR #84 は #74 の受け入れ条件の大半を満たしているが、そのままマージすると診断結果が実行時の挙動と食い違う。
マージ前に直したい点は 4 つある。

1. ロードに渡す名前を実行時と揃える（`embedded-template` を「正常」と誤報する）。
2. 破損した `checksums.json` を検出する。
3. NodeMap の欠如だけでは `--strict` を失敗させない。
4. 健全な parser と ABI 範囲外のテストを足す。

順序はロードマップどおり #83、#84 の順がよい。
#83 より先に #84 を入れると、上流リリースの行が古い固定値（v5.0）を報告し続ける。

## 現行コードで `doctor` の設計に効く事実

| 事実 | 場所 | 確認方法 |
| --- | --- | --- |
| CLI の `parser_dir` は `~/.textbringer/parsers/{platform}` 固定で、実行時の 3 段探索（`CONFIG[:tree_sitter_parser_dir]`、`~/.textbringer/parsers/{platform}`、gem 内 `parsers/{platform}`）と別実装 | `exe/textbringer-tree-sitter` の `parser_dir`、`TreeSitterConfig.parser_search_paths` | コードを読んだ |
| CLI だけ `FAVEOD_VERSION = "v5.0"`。他の 4 箇所は v5.5、上流の最新は v5.6 | `exe/textbringer-tree-sitter` 冒頭 | grep と GitHub API |
| `get-all` は tarball 内のファイル名をそのままコピーする。`get` は `LanguageAliases.normalize` 後の名前で置く | `get_all`、`download_faveod_parser` | コードを読んだ。このマシンに `libtree-sitter-c-sharp.dylib` と `libtree-sitter-php_only.dylib` が実在する |
| `generate_node_map` は `-` を `_` に変えた名前で `TreeSitter::Language.load` を呼ぶ。実行時の `get_parser` は変えない | `generate_node_map`、`TreeSitterAdapter` の `get_parser` | コードを読んだ。`LanguageAliases.normalize("embedded-template")` が `"embedded-template"` を返すことを Ruby で確認 |
| `checksums.json` は tarball の URL をキーにした SHA-256 で、展開後のバイナリは検証できない | `load_checksums` | コードを読んだ |
| 同梱 NodeMap は 21 言語。`embedded-template` には無い | `NodeMaps.available_languages`、`NodeMaps.for` | Ruby で確認（21、`nil`） |
| `TreeSitter::TreeSitterError` は `Exception` 直下で、`StandardError` ではない | ruby_tree_sitter 2.1.1 | `ancestors` を Ruby で確認 |

`~/.textbringer.rb` はエディタ本体の定数を前提にした任意の Ruby コードなので、CLI からは読み込まない。

### ロード時のシンボル名

Faveod の配布物には、ファイル名から機械的に導けないシンボルを持つものがある。
このマシンの dylib を `nm` で調べた結果は次のとおり。

| parser | 実際のシンボル | 実行時（`get_parser`）が渡す名前 | PR #84 の doctor が渡す名前 |
| --- | --- | --- | --- |
| embedded-template | `tree_sitter_embedded_template` | `embedded-template`（失敗） | `embedded_template`（成功） |
| csharp | `tree_sitter_c_sharp` | `csharp`（失敗） | `csharp`（失敗） |
| cobol | `tree_sitter_COBOL` | `cobol`（失敗） | `cobol`（失敗） |

シンボルは今回 `nm` で確認した。
ロードの成否は先行の確認（PR #84 を `main` に仮マージして `doctor` を実行）の記録による。

`embedded-template` では doctor が成功と言い、エディタは読めない。
診断ツールとしては逆向きの誤りである。
csharp と cobol は doctor の問題ではなく実行時の不具合で、同梱 NodeMap があるのにハイライトが黙って無効になる。
対応する issue はまだ無い。

## 診断項目

| # | セクション | 見るもの | `--strict` で失敗にする | 警告か情報にとどめる |
| --- | --- | --- | --- | --- |
| 1 | Environment | platform、dylib の拡張子、Ruby と ruby_tree_sitter の版、対応 ABI 範囲（`MIN_COMPATIBLE_LANGUAGE_VERSION..LANGUAGE_VERSION`）、探索パスの一覧 | ruby_tree_sitter が読み込めない | parser ディレクトリが未作成、`TEXTBRINGER_TREE_SITTER_NO_DOWNLOAD` が設定済み |
| 2 | Installed parsers | ディレクトリ内の `libtree-sitter-*` を走査し、サイズ、mtime、読み取り可否を出す | 0 バイト、読み取り不可 | 0 件、`all_languages` に無いファイル、別名のままで実行時から見えないファイル（`libtree-sitter-c-sharp.*`） |
| 3 | Load と ABI | 実行時と同じ名前で `TreeSitter::Language.load` し、`version` が対応範囲内か見る | ロード失敗、ABI 範囲外 | 別名でだけロードできた場合の補足 |
| 4 | Node maps | `bundled`、`user-defined`、`bundled + user override`、`missing` を判定する | なし | `missing`（ハイライトが効かない旨と `generate-map` の案内） |
| 5 | Checksums | ファイルの有無、JSON として読めるか、トップレベルが Hash か、値が 64 桁の hex か | パース失敗、Hash でない、値の形式が不正 | ファイル未作成、現在の固定版の URL が未記録 |
| 6 | Upstream release | 固定版と GitHub の latest を比べる（タイムアウト 5 秒） | なし | オフライン、タイムアウト、新リリースあり、`--offline` によるスキップ |

### NodeMap の欠如を失敗にしない理由

NodeMap は正常な導入手順でも欠ける。
`get-all` は NodeMap を生成せず、`get <lang> --no-map` もある。
Faveod の tarball に含まれる `embedded-template` には同梱 NodeMap が無いので、`get-all` を実行しただけの環境は、何も壊れていなくても strict が通らなくなる。
#74 の受け入れ条件も「壊れた、または非互換の parser は警告」としか求めていない。

PR #84 の `doctor_check_parser` は欠如時に `problem = true` を立てる。
この代入を外し、集計は警告数と失敗件数を分けて出す（例: `1 warning, 0 problems`）。

採用時の期待値は次のとおり。
通常の `doctor` はどの行でも 0 を返す。

| 条件 | 表示 | `--strict` |
| --- | --- | --- |
| 実行時の名前でロード成功、ABI 適合、NodeMap あり | 正常 | 0 |
| 同じ条件で NodeMap だけ欠如 | NodeMap の警告 | 0 |
| 別名でだけロード成功、NodeMap 欠如 | 実行時ロード失敗と NodeMap の警告 | 1 |
| ABI 範囲外、NodeMap 欠如 | ABI 不適合と NodeMap の警告 | 1 |

現状の `embedded-template` は実行時の名前でロードできないので、修正後も strict は 1 になる。
確認するのは終了コードだけでなく、失敗理由が NodeMap ではなくロード失敗になっていることである。

### 走査の対象

`all_languages`（28 言語）を回すと、未インストールの 20 件以上が並んで `list` と重複し、問題のある parser が埋もれる。
さらに `get-all` や手動配置で入ったファイルを見落とす。
実ファイルを主対象にし、未インストール分は `Installed: 5 / 28 curated languages` のような 1 行にまとめる。

### 探索パスの見せ方

実行時は言語ごとに 3 つの探索パスを順に見るので、「有効なディレクトリ」は 1 つに決まらない。
探索パスの一覧を出したうえで、parser ごとに解決先を示す。

`~/.textbringer.rb` を正規表現で静的に走査して `CONFIG[:tree_sitter_parser_dir]` を拾う案は採らない。
`File.expand_path` や変数経由の指定を拾えず、「未設定」と誤表示するおそれがある。
`--parser-dir DIR` と固定のヒント 1 行で足りる。

### `checksums.json` の扱い

`load_checksums` はパース失敗を握りつぶして `{}` を返す。
`doctor` がこれをそのまま使うと、破損と未作成を区別できない。
`doctor` では存在を確かめてから自前でパースする。

## CLI の形

```text
textbringer-tree-sitter doctor [options]

Options:
  --strict           Exit 1 if any problem is found
  --offline          Skip the upstream release check
  --parser-dir DIR   Diagnose a specific parser directory
```

#74 が必須とするのは `doctor` と `doctor --strict` である。
`--offline` は `TEXTBRINGER_TREE_SITTER_NO_DOWNLOAD` と同じ扱いにし、オフライン環境で 5 秒待たされるのを防ぐ。
`--parser-dir` は任意で、後回しにしてよい。

| 実行 | 問題なし | 警告だけ（NodeMap 欠如など） | 失敗あり（ロード失敗、ABI 範囲外、checksums 破損） | オフライン、新リリースあり | 不正なオプション |
| --- | --- | --- | --- | --- | --- |
| `doctor` | 0 | 0 | 0 | 0 | 1 |
| `doctor --strict` | 0 | 0 | 1 | 0 | 1 |

出力は `list` と同じ流儀（`=== ... ===` の見出し、2 スペースのインデント、`[✓]` と `[!]`）のプレーンテキストにする。

```text
=== textbringer-tree-sitter doctor ===

Environment:
  Platform:         darwin-arm64 (Faveod: macos-arm64, ext: .dylib)
  Ruby:             4.0.10
  ruby_tree_sitter: 2.1.1 (supported ABI: 6..15)
  Parser search paths (priority order):
    1. CONFIG[:tree_sitter_parser_dir] (not visible to the CLI; pass --parser-dir to check it)
    2. /Users/alice/.textbringer/parsers/darwin-arm64 [3 files]
    3. /path/to/gem/parsers/darwin-arm64 [empty]

Installed parsers (3 files):
  [✓] ruby                 4.3 MB
      load: OK (ABI 15)
      node map: bundled
  [!] csharp               5.7 MB
      load: FAILED (symbol tree_sitter_csharp not found)
      node map: bundled
  [✓] zig                  710.7 KB
      load: OK (ABI 14)
      node map: missing (highlighting unavailable; try: textbringer-tree-sitter generate-map zig)

Checksums (/Users/alice/.textbringer/parsers/checksums.json):
  OK (2 recorded tarball URLs; verifies downloads, not installed binaries)

Upstream release:
  Faveod/tree-sitter-parsers: pinned v5.5, latest v5.6

Summary: 1 warning, 1 problem (run with --strict to exit non-zero)
```

ABI の範囲とバージョンは実装が定数から読むので、例の数字に意味は無い。

## 他のサブコマンドとの関係

`list` は「何を入れられるか、何が入っているか」の一覧、`path` はスクリプト向けの 1 行出力である。
`doctor` は「入れたものが実際に動くか」を確かめる。
`doctor` はファイルを一切書かない（`FileUtils.mkdir_p` も `save_checksums` も呼ばない）。

コードの置き場所は、今回は PR #84 と同じく CLI クラスへの追加でよい。
`lib/textbringer/tree_sitter/` への切り出しは、`FAVEOD_VERSION` の一元化と合わせて別 issue にするのが筋である。

## PR #84 の残課題

PR #84 が満たしているのは、`doctor` と `--strict` の基本動作、外部依存なしのプレーンテキスト出力、ロード時の例外の捕捉と ABI 範囲の確認、同梱とユーザー定義の両方の NodeMap の確認、上流確認のタイムアウトである。
GitHub 上は `MERGEABLE` で、`main` から 7 コミット遅れている。
CI の成功は当時の `main` に対するものである。

| 優先度 | 項目 | PR #84 の現状 | 直し方 |
| --- | --- | --- | --- |
| 高 | ロードに渡す名前が実行時と違う | `lang_for_load` で `-` を `_` に変えて渡す。`embedded-template` を正常と報告する | 実行時と同じ名前でロードした結果を合否に使う。別名での成功は補足にとどめる |
| 高 | 破損した `checksums.json` | `load_checksums` 経由なので「未記録」と表示され、テストもそれを許している | 存在してパースできない場合は失敗として報告する。Hash でない場合も同様（Codex のレビュー指摘が未解決） |
| 高 | NodeMap 欠如で strict が落ちる | `problem = true` | 警告にとどめる（上の節） |
| 高 | 健全な parser と ABI 範囲外のテストが無い | テストはすべて偽ファイルで、`Language.load` をスタブした正常系が無い | #74 の受け入れ条件「healthy parser」に対応するテストを足す |
| 中 | 実ファイルを走査しない | `all_languages` を回すので `libtree-sitter-c-sharp.*` や `php_only` を見ない | 実ファイルを主対象にする |
| 中 | オフライン指定 | 内部引数 `check_upstream:` はあるが、`--offline` も環境変数の参照も無い | 両方に対応する |
| 中 | 上流確認の経路にテストが無い | PR 本文に既知の不足として記載 | `URI.open` をスタブして、正常、更新あり、通信失敗を試す |
| 中 | 上流確認の文言 | `v5.0 installed, v5.6 available` と出る。v5.0 は CLI の固定値で、インストール済みの版ではない | `pinned` と書く。#83 を先に入れる |
| 中 | 探索パスの表示 | 固定のヒント 1 行だけ（Codex のレビュー指摘が未解決） | 3 段の探索パスと parser ごとの解決先を出す |
| 低 | サイズ表示 | KB 止まり（cobol が `12804.6 KB`） | MB に対応する |
| 低 | `require "tree_sitter"` の位置 | parser ごとのループ内 | ループの前で 1 回だけ読み、未インストールのメッセージが重複しないようにする |

## `doctor` の外で見つかった不具合

どれも issue は立てていない。

- csharp と cobol が実行時にロードできない（上のシンボル表）。ロード用の名前解決を、ファイル名や NodeMap 名の規則から分けて持つ必要がある。
- `generate_node_map` は `rescue => e` でロード失敗を受けるが、`TreeSitter::TreeSitterError` は `StandardError` ではないので捕捉できない。
- `get-all` が C# のファイル名を正規化しない（[#93 のメモ](93-faveod-v5.6-bump.md) で扱う）。

## 確認していないこと

- PR #84 の `doctor` を今回は実行していない。ロードの成否と実機出力は先行の確認の記録による（仮マージしたツリーで 157 runs、0 failures、このマシンで `doctor --strict` が 1 を返した）。
- Linux（`.so`）での挙動。
