# #80 Injection S3: ERB support via `embedded-template` parser 調査・設計メモ

- 対象: [#80](https://github.com/yancya/textbringer-tree-sitter/issues/80)（親 issue [#77](https://github.com/yancya/textbringer-tree-sitter/issues/77)）
- 関連 PR: [PR #89](https://github.com/yancya/textbringer-tree-sitter/pull/89)（S3）、[PR #86](https://github.com/yancya/textbringer-tree-sitter/pull/86)（S1）、[PR #87](https://github.com/yancya/textbringer-tree-sitter/pull/87)（S2）、[PR #91](https://github.com/yancya/textbringer-tree-sitter/pull/91)（S4）、[PR #95](https://github.com/yancya/textbringer-tree-sitter/pull/95)（#88）
- 比較した版: `main` の `2eb4c04`（v3.0.0）、PR #86（`4db5111`）、PR #87（`b6afab5`）、PR #89（`e2a2de4`）、PR #91（`e19b8d4`）、PR #95（`089dd98`）
- 確認日: 2026-12-31
- 性質: 現行コードと `embedded-template` parser の実測に基づく設計と判断材料の整理。`lib/` への実装、PR #89 への push、マージ、リリースはしていない。

コードの参照はファイル名とメソッド名で示す（`main` と各 PR で行番号がずれるため）。

## 結論

`embedded-template` parser 自体は Faveod prebuilt として利用可能で、ABI も現行 `ruby_tree_sitter`（2.1.1、対応 ABI 6〜15）に適合している（ABI 14）。ERB サポート自体は実現可能である。

ただし、既存のオープン PR [#89](https://github.com/yancya/textbringer-tree-sitter/pull/89) は **そのままマージせず、修正 commit を積んでからマージ（条件付き採用可）** とするのが妥当である。実パーサーでの検証により、PR #89 には以下の 4 つの実害が確認された。

1. **HTML `content` のノード単位パースによる分断破損（Codex P2 指摘）**: `<a href="<%= url %>" class="<%= cls %>">` のようなタグ・属性を跨ぐ ERB で後続の属性名（`class`）が `text` に、閉じタグや本文が `ERROR` に崩れる。
2. **Ruby `code` のノード単位パースによる制御構造キーワードの誤判定**: `<% else %>`、`<% elsif ... %>`、`<% end %>`、`<% when ... %>`、`<% rescue ... %>`、`<% ensure %>` が単独では Ruby の文脈を失い、すべて `identifier`（`:variable`）として塗られ、`:keyword` にならない。
3. **`comment_directive` と `<%#` の重なりによるコメント本文の着色消失**: `main` の `visit_node` + Textbringer の flat highlight model では `<%#` の終了オフセットが `comment_directive` の `:comment` を打ち消し、コメント本文（` ERB comment `）が無色になる。
4. **`:property` 問題（#88 / PR #95）と `LanguageAliases` の未整備**: `main` の既定レベル 3 では `:property` が無効なため HTML の `tag_name` / `attribute_name` が一切塗られない。また `:embedded_template` / `:erb` の別名が正規化されないため、#80 本文や CLI の `generate_node_map` が生成する `:embedded_template` と整合しない。

加えて、`ruby_tree_sitter` 2.1.1 には Tree-sitter ネイティブの `Parser#included_ranges=` と `TreeSitter::Range` が公開されていることを実測で確認した。**HTML は `included_ranges=` ＋ range クリップ、Ruby は改行連結（`"\n"` join）＋ offset map** に切り替えることで、上記 1・2 をまとめて解消でき、さらに S4（PR #91）の 10 エントリ LRU キャッシュが ERB 1 ファイルでスラッシングする問題も同時に防げる。

---

## 1. `embedded-template` parser の利用可能性（実測）

### 配布・インストール経路

| 項目 | 現行 `main` の状態 | 確認場所 |
| --- | --- | --- |
| Faveod prebuilt 対象 | `FAVEOD_PARSERS` に `"embedded-template"` を含む | `exe/textbringer-tree-sitter` |
| `gem install` 自動導入 | `DEFAULT_PARSERS = %w[ruby python javascript json bash]` のみ（`embedded-template`・`html` は含まれない） | `ext/textbringer_tree_sitter/extconf.rb` |
| CLI 固定版 | `FAVEOD_VERSION = "v5.0"`（他は v5.5、上流最新 v5.6。別件 #93 / PR #96 で調査済み） | `exe/textbringer-tree-sitter` |
| CI での導入 | `.github/workflows/ci.yml` はパーサー取得を実行しない。`scripts/download_parsers.sh` の既定も `ruby`・`markdown` のみ | `.github/workflows/ci.yml`、`scripts/download_parsers.sh` |
| README 記載 | 「Ready to Use (Prebuilt + Node Map Included)」表に `embedded-template` が既に掲載されているが、実態は NodeMap・Mode・ロード対応いずれも未実装 | `README.md` |

### バイナリ・シンボル・ABI（darwin-arm64 実機確認）

ローカルの `~/.textbringer/parsers/darwin-arm64/` に導入済みの 3 パーサーで確認した。

| パーサー | ファイル名 | サイズ | エクスポートシンボル（`nm -gU`） | ABI 版 | `ruby_tree_sitter` 2.1.1 対応（6〜15） |
| --- | --- | --- | --- | --- | --- |
| `embedded-template` | `libtree-sitter-embedded-template.dylib` | 33,864 B | `_tree_sitter_embedded_template` | 14 | 適合 |
| `html` | `libtree-sitter-html.dylib` | 51,720 B | （ロード成功） | 14 | 適合 |
| `ruby` | `libtree-sitter-ruby.dylib` | 4,545,208 B | （ロード成功） | 14 | 適合 |

`TreeSitter::Language.load` の呼び出し結果:

- `TreeSitter::Language.load("embedded-template", path)` → **失敗**: `TreeSitter::SymbolNotFoundError`（`dlsym(..., tree_sitter_embedded-template): symbol not found`）
- `TreeSitter::Language.load("embedded_template", path)` → **成功**（`version=14`, `symbol_count=30`）

現行 `main` の `TreeSitterAdapter#get_parser` は `LanguageAliases.normalize` の戻り値（ハイフンを保持した `"embedded-template"`）をそのまま `Language.load` に渡すため、実行時に必ずロード失敗する。同じ不具合は `test/textbringer/tree_sitter/test_node_map_validator.rb` の `NodeMapValidator.available_node_types` にもある。

### `embedded-template` grammar 全 30 シンボルと PR #89 の差分

`language.symbol_count`（30 個）を全件ダンプした結果を分類すると次のとおり。

| 種別 | シンボル | PR #89 の扱い | 備考 |
| --- | --- | --- | --- |
| `:regular`（8） | `template` | 未マップ（ルート） | 妥当 |
| | `content` | 未マップ（injection 対象） | `html` へ inject。**ただし `<%%` を子に持つ場合があり常に葉ではない** |
| | `directive` | 未マップ（injection 親） | 子 `code` を `ruby` へ inject |
| | `output_directive` | 未マップ（injection 親） | 子 `code` を `ruby` へ inject。`<%-` もここに分類される |
| | `code` | 未マップ（injection 対象） | `directive` / `output_directive` / `graphql_directive` の子 |
| | `comment_directive` | `:comment` | **要注意**: 親を `:comment` にすると `<%#` と干渉し本文が消える（後述） |
| | `comment` | `:comment` | `comment_directive` の子（コメント本文） |
| | `graphql_directive` | **未記載** | Shopify `graphql-client` 向け ERB 拡張。子 `code` は Ruby ではない |
| `:anonymous`（16） | `<%`, `<%=`, `<%==`, `<%_`, `<%|`, `<%-`, `<%%`, `<%#`, `%>`, `-%>`, `_%>`, `%%>`, `=%>` | `:keyword`（13 個） | delimiter 類 |
| | `<%|=`, `<%|==`, `<%graphql` | **未記載（3 個抜け）** | 実パースで `output_directive` / `graphql_directive` の開始タグとして出現を確認 |
| `:auxiliary`（6） | `end`, `code_token1`, `content_token1`, `template_repeat1`, `code_repeat1`, `content_repeat1` | 対象外 | grammar 内部補助ノード |

実パースで確認した構文上の注意点:

- `<%- a = 1 -%>` は `directive` ではなく `output_directive` になる（開始 `<%-`、子 `code`、終了 `-%>`）。両方とも `:ruby` を inject するため挙動上は問題ない。
- `<%% literal %%>` は `content` ノードになり、その子に匿名ノード `<%%` を持つ（`content` は常に葉とは限らない）。
- `<%graphql ... %>` は `graphql_directive`（子: `<%graphql`, `code`, `%>`）になる。ここへ `:ruby` を inject してはいけない（`directive` / `output_directive` のみに限定する PR #89 の方針は正しい）。
- 日本語などのマルチバイト文字を含む `<p>こんにちは<%= "世界" %></p><%# 日本語コメント %>` でも、`content` / `code` / `comment` の `start_byte` / `end_byte` は UTF-8 バイト位置と一致する。

---

## 2. 現行コード（`main` / Textbringer 28）の制約と前提

### Textbringer 28 コアの Mode とファイル選択

Ruby 4.0.10 + Textbringer 28 で `Textbringer::Mode.list` を確認した結果、コアに `ERBMode` も `HTMLMode` も存在しない（組み込みの言語モードは `RubyMode` と `CMode` のみ）。

`Textbringer::Commands` の `find_file`（`textbringer-28/lib/textbringer/commands/files.rb`）は `Mode.list.find` で `m.file_name_pattern =~ File.basename(buffer.file_name)` に最初に一致したモードを選ぶ。`textbringer_plugin.rb` 読み込み後に生成済みの全モードの `file_name_pattern` はすべて末尾が `$` または `\z` でアンカーされているため、`.html.erb`・`.erb`・`.yml.erb`・`.js.erb` は既存モードのいずれにもマッチしないことを実機で確認した。

したがって、`textbringer_plugin.rb` に以下を追加すれば、`embedded-template` パーサー導入環境で `ERBMode < ProgrammingMode`（`indent_line` は no-op）が自動生成され、`.html.erb` や `.erb` を開いた際に自動で `ERBMode` が選ばれる。

- `MODE_LANGUAGE_MAP`: `"ERBMode" => :"embedded-template"`
- `LANGUAGE_FILE_PATTERNS`: `:"embedded-template" => /\.erb$/i`（`.rhtml` も対象にするかは判断点）

なお、`embedded-template` パーサーが未インストールの環境では他言語（`HTMLMode`・`HCLMode` 等）と同じく `ERBMode` は生成されない。`embedded-template` だけ導入済みで `html` や `ruby` が未導入の場合は、PR #86 の `get_injected_parser` が `nil` をキャッシュして黙ってスキップするためクラッシュせず、delimiter とコメントだけ塗られる（graceful degradation）。

### `LanguageAliases` と CLI `generate_node_map` の不整合

現行 `LanguageAliases.normalize` はエイリアス表に無いハイフンをそのまま残す仕様である。

| 入力 | `LanguageAliases.normalize` | `LanguageAliases.to_sym` |
| --- | --- | --- |
| `"embedded-template"` | `"embedded-template"` | `:"embedded-template"` |
| `"embedded_template"` | `"embedded_template"` | `:embedded_template` |
| `"erb"` | `"erb"` | `:erb` |

これにより次の不整合が生じる。

- #80 の issue 本文は `InjectionMaps.register(:embedded_template, ...)` / `use_tree_sitter(:embedded_template)` を想定しているが、`default_maps` が `:"embedded-template"` キーだと `NodeMaps.for(:embedded_template)` と `InjectionMaps.for(:embedded_template)` が `nil` になり、`parser_available?(:embedded_template)` も `libtree-sitter-embedded_template.dylib` を探して `false` になる。
- `exe/textbringer-tree-sitter` の `generate_node_map` は `lang = normalized.to_s.gsub("-", "_")` を使って `~/.textbringer/tree_sitter/node_maps/embedded_template.rb` を生成し、ファイル内で `register(:embedded_template, EMBEDDED_TEMPLATE)` を呼ぶ。エイリアスが無いと、ユーザーが `generate-map embedded-template` で作ったカスタム NodeMap が `ERBMode`（`:"embedded-template"`）から参照されない。
- PR #89 自身の `test_self_injection_when_content_type_equals_node_type` も `:embedded_template` を直接 `register` しており、本番のキー名 `:"embedded-template"` とずれている。

`LanguageAliases::ALIASES` に `"embedded-template" => ["embedded_template", "erb"]` を追加すれば、ファイル名解決（`libtree-sitter-embedded-template.*`）・`NodeMaps`・`InjectionMaps`・`generate_node_map`・ユーザー設定（`use_tree_sitter(:erb)` / `:embedded_template`）が一貫する。`test_language_aliases.rb` の既存テスト `assert_equal "embedded-template", LanguageAliases.normalize("embedded-template")` とも整合する。

### `:property`（#88 / PR #95）と flat highlight model

Textbringer の `Window#redisplay`（`textbringer-28/lib/textbringer/window.rb`）はスタックを持たないフラットな状態機械である。

```ruby
if @highlight_off[@buffer.point]
  @current_hl_face = nil
  apply_window_attrs(@window)
end
if face = @highlight_on[@buffer.point]
  @current_hl_face = face
  apply_window_attrs(@window)
end
```

1. 現行 `main` の `HIGHLIGHT_LEVELS` は `:property` をレベル 4 に置いており、既定レベル 3 では `node_maps/html.rb` の `tag_name`・`attribute_name` がすべてフィルタされる。
2. 仮に `:property` を有効にしても、`main` の `visit_node` は親ノードと同じ face を持つ葉ノードを無条件でスキップする。`node_maps/html.rb` はコンテナ（`document`・`element`・`start_tag` 等）も `:property` にマップしているため、最初の子トークン（文字列等）の `highlight_off` で親の `:property` が切れた後、後続の `tag_name` / `attribute_name` 葉が塗られない（PR #95 で詳しく実測・修正済み）。
3. 同じ仕組みにより、PR #89 の `node_maps/embedded_template.rb` が `comment_directive`（親）と `comment`（子）をともに `:comment`、子 delimiter `<%#` と `%>` を `:keyword` にマップすると、次の現象が起きる。

```text
入力: "<%# ERB comment %>\n"
  comment_directive [0..18] :comment  -> on[0]=:comment, off[18]=true
  <%#               [0..3]  :keyword  -> on[0]=:keyword, off[3]=true
  comment           [3..16] :comment  -> main の visit_node は covered_face==:comment でスキップ
  %>                [16..18]:keyword  -> on[16]=:keyword, off[18]=true

描画結果（main の visit_node）:
  [0..3]   "<%#"            -> :keyword
  [3..16]  " ERB comment "  -> nil（コメント本文が消える）
  [16..18] "%>"             -> :keyword
```

`EMBEDDED_TEMPLATE_FEATURES` からコンテナの `comment_directive` を外して葉の `comment` のみにすれば、`main`・PR #95 のどちらでも `[0..3]` `:keyword`、`[3..16]` `:comment`、`[16..18]` `:keyword` と意図どおり塗られる。

---

## 3. 既存 PR #89 の評価と実測による問題点

### `main`（`2eb4c04`）との統合状態

- `git merge-tree origin/main origin/feat/injection-s3-erb` はコンフリクトなし（exit 0、13 files changed, 818 insertions, 2 deletions）。
- マージ済みツリーでの `bundle exec rake test`（Ruby 4.0.10）: **179 runs, 889 assertions, 0 failures, 0 errors, 0 skips**。
- ただし PR #89 は `feat/injection-s2-ruby-heredoc`（#87）→ `feat/injection-s1-core-engine`（#86）の上に積まれており、#86 は `main` から 7 commit 遅れている。

### テストだけでは検出されていない実害（実パーサー検証）

#### 問題 A: HTML `content` のノード単位パースで分断タグが壊れる（Codex P2）

入力: `<a href="<%= url %>" class="<%= cls %>">link</a>\n<div <%= attrs %>>hello</div>\n`

PR #89 は各 `content` ノードを単独の HTML 文書として `parser.parse_string(nil, slice)` に渡すため、実パーサーでは以下のとおり崩れる。

| `content` 断片 | PR #89（ノード単位パース）の AST | 影響 |
| --- | --- | --- |
| `<a href="` | `ERROR` 内に `tag_name("a")`, `attribute_name("href")` | 一応残るがエラーリカバリ依存 |
| `" class="` | `document > text("\" class=\"")` | **`class` が `attribute_name` ではなく `text`（`:string`）になる** |
| `">link</a>\n<div ` | `text("\"")`, `ERROR(">link</a>")`, `self_closing_tag("<div")` | **`link` と閉じタグ `</a>` の `a` が `ERROR` になり色が消える** |
| `>hello</div>\n` | `ERROR(">hello</div>")` | **`hello` と閉じタグ `</div>` の `div` が `ERROR` になり色が消える** |

#### 問題 B: Ruby `code` のノード単位パースで制御構造キーワードが壊れる（PR #89 未指摘）

入力:

```erb
<% if a %>1<% elsif b %>2<% else %>3<% end %>
<% case x %><% when :a %>A<% end %>
<% begin %>1<% rescue => e %>2<% ensure %>3<% end %>
```

各 `code` 断片を単独で `tree-sitter-ruby` に渡した実測結果:

| `code` 断片 | ノード単位パースの型 | 割り当たる face | 期待する face |
| --- | --- | --- | --- |
| `" if a "` | `ERROR > if`, `identifier("a")` | `:keyword` | `:keyword` |
| `" elsif b "` | `identifier("elsif")`, `identifier("b")` | **`:variable`（誤）** | `:keyword` |
| `" else "` | `identifier("else")` | **`:variable`（誤）** | `:keyword` |
| `" end "` | `identifier("end")` | **`:variable`（誤）** | `:keyword` |
| `" case x "` | `ERROR > case`, `identifier("x")` | `:keyword` | `:keyword` |
| `" when :a "` | `identifier("when")`, `simple_symbol(":a")` | **`:variable`（誤）** | `:keyword` |
| `" begin "` | `ERROR > begin` | `:keyword` | `:keyword` |
| `" rescue => e "` | `identifier("rescue")`, `=>`, `identifier("e")` | **`:variable`（誤）** | `:keyword` |
| `" ensure "` | `identifier("ensure")` | **`:variable`（誤）** | `:keyword` |

ERB で最頻出の `<% end %>` や `<% else %>` を含め、開始以外の制御キーワードが軒並み `identifier`（白）になる。PR #89 の手動検証では `if` と `end` のうち `if` だけを見て見落とした可能性が高い。

#### 問題 C: `test_plugin_integration.rb` の形骸化とテスト不足

- PR #89 が追加した `test_mode_language_map_includes_erb` はテスト内に書いたローカル変数 `mode_language_map = { "ERBMode" => :"embedded-template" }` を検証しており、`lib/textbringer_plugin.rb` の `MODE_LANGUAGE_MAP` を検証していない（既存 `test_mode_language_map_includes_markdown` と同じパターン）。
- 実パーサー（`embedded-template` + `html` + `ruby`）を使った end-to-end ハイライト検証テスト（#80 受け入れ条件の「HTML tag names highlighted inside content; Ruby keywords highlighted inside code nodes; delimiters get their own face」）が PR #89 には無い（`FakeParser` の単体テストのみ）。
- `NodeMapValidator`（`test/textbringer/tree_sitter/test_node_map_validator.rb`）にも `embedded-template` の検証テストが追加されていない（追加するには `NodeMapValidator.available_node_types` 側の `.tr("-", "_")` 対応も必要）。

#### 問題 D: S4 キャッシュ（PR #91）との相性

PR #91 は `@injected_tree_cache` を `[language, text.hash]` キー・LRU 上限 10 で実装している。ノード単位パースのままだと、ERB タグが 10 個以上あるごく普通のテンプレート 1 ファイルだけで 1 回の `highlight` 中に 20〜100 個の断片が生成され、LRU 上限 10 を毎パス溢れて **キャッシュヒット率が 0% に近くなる**。

---

## 4. 推奨設計

### 4.1 結合パース戦略: HTML は `included_ranges=`、Ruby は改行連結

`ruby_tree_sitter` 2.1.1 を検査した結果、`TreeSitter::Parser` は `included_ranges` / `included_ranges=` を、`TreeSitter::Range` は `start_byte=` / `end_byte=` / `start_point=` / `end_point=` を公開していることを確認した。

ただし、**HTML と Ruby で同じ方式を単純適用すると Ruby に罠がある** ことが実測で判明した。

#### HTML（`content`）: `Parser#included_ranges=` ＋ range クリップ

- 全 `content` ノードの `(start_byte, end_byte, start_point, end_point)` を `TreeSitter::Range` 配列にして `html_parser.included_ranges = ranges` を設定し、バッファ全体 `source` を 1 回だけ `parse_string(nil, source)` する（パース後は `html_parser.included_ranges = []` でリセットする）。
- 実測結果:
  - `<a href="<%= url %>" class="<%= cls %>">link</a>\n<div <%= attrs %>>hello</div>\n` → **`has_error=false`**。`a`・`href`・`class`・`link`・`</a>`・`div`・`hello`・`</div>` すべて正しくパースされる。
  - 条件分岐で開きタグが重複する `<% if cond %><div class="a"><% else %><div class="b"><% end %>hello</div>` → 構文上 `has_error=true` だが、3 つの `tag_name("div")`・2 つの `attribute_name("class")`・`attribute_value`・`text("hello")` すべて正しく抽出される。
  - HTML コメント内 ERB `<!-- hello <%= name %> -->` → `comment [0..26]`。
  - 属性値内 ERB `<div class="a <%= extra %> b">` → `attribute_value [12..28]`。
  - 日本語マルチバイト `<p title="日本語<%= suffix %>">こんにちは<%= "世界" %></p>` → **`has_error=false`**、バイトオフセット一致。
- **必須の補足処理（range クリップ）**: `included_ranges=` を使うと、`attribute_value [12..28]` や `comment [0..26]` のように **除外された ERB 領域を跨ぐノード** が生まれる。Textbringer の flat highlight model でそのまま `ctx.highlight(12, 28, :string)` を呼ぶと、ERB 終了タグ `%>` の `highlight_off[26]` で色が切れ、後半の `" b"`（`[26..28]`）や `" -->"`（`[61..65]`）が無色になる。各ノードの `[start_byte, end_byte]` を `content` の範囲配列と交差（クリップ）して区間ごとに出力すれば、ERB 領域を上書きせず後半も確実に塗られる。
- HTML のコンテナノード（`document`・`element`・`start_tag`・`quoted_attribute_value`）をクリップ出力すると各 `content` 先頭でわずかに色のにじみが起きうるが、これは PR #95 と同根の `node_maps/html.rb` のコンテナ問題であり、結合パスでは葉のみ出力するか `node_maps/html.rb` の整理と合わせる（後述）。

#### Ruby（`code`）: `included_ranges=` の罠と改行連結（`"\n"` join + offset map）

`included_ranges=` を Ruby の `code` ノード列にそのまま適用すると、以下の実測のとおり **ERB 内の Ruby `#` コメントが後続の `<% end %>` まで飲み込む**。

```erb
<% if x %>
<% # comment %>
<% end %>
```

`code` の範囲は `" if x "`・`" # comment "`・`" end "` であり、行末の `\n` は `content` 側にあるため `included_ranges` から除外される。Tree-sitter は除外領域を飛ばして字句解析を繋ぐため、`# comment ` の直後に改行が来ず、次の `code` 範囲の `end ` まで 1 つの `comment` トークンとして消費される（`has_error=true`、`comment("# comment %>\n<% end ")`）。

一方、`code` 断片を `"\n"` で連結して 1 本の Ruby ソースを作り、`[joined_start, joined_end, orig_start_byte]` のセグメント対応表で元バッファのバイト位置へ戻す方式を実測すると、テストした全ケースで **`has_error=false`** になった。

| ケース | ノード単位（PR #89） | `included_ranges=` | `"\n"` 連結（推奨） |
| --- | --- | --- | --- |
| `<% if a %>...<% elsif b %>...<% else %>...<% end %>` | `elsif`/`else`/`end` が `identifier`（誤） | `has_error=false`、全キーワード正常 | `has_error=false`、全キーワード正常 |
| `<% case x %><% when :a %>...<% end %>` | `when`/`end` が `identifier`（誤） | `has_error=false`、全キーワード正常 | `has_error=false`、全キーワード正常 |
| `<% begin %>...<% rescue => e %>...<% ensure %>...<% end %>` | `rescue`/`ensure`/`end` が `identifier`（誤） | `has_error=false`、全キーワード正常 | `has_error=false`、全キーワード正常 |
| `<%= form_with(...) do \|f\| %>...<% end %>` | `end` が `identifier`（誤） | `has_error=false`、全キーワード正常 | `has_error=false`、全キーワード正常 |
| `<% if x %>\n<% # comment %>\n<% end %>` | `end` が `identifier`（誤） | **`has_error=true`（`end` がコメントに飲まれる）** | **`has_error=false`（`comment` と `end` 正常）** |
| `<% if x %><% # comment %><% end %>` | `end` が `identifier`（誤） | **`has_error=true`（`end` がコメントに飲まれる）** | **`has_error=false`（`comment` と `end` 正常）** |
| `<%= foo %><%= bar %>` | 正常 | 正常 | 正常 |
| `<% a = 1 %><% b = 2 %>` | 正常 | 正常 | 正常 |

### 4.2 3 方式の実測比較（Textbringer 描画シミュレーション）

入力テンプレート:

```erb
<%# ERB comment %>
<% if @user %>
  <a href="<%= @user.url %>" class="<%= cls %>">こんにちは<%= @user.name %></a>
<% else %>
  <p>Guest</p>
<% end %>
```

`Window#redisplay` のフラットな `highlight_on` / `highlight_off` を再生して各トークンの描画 face を実測した結果:

| トークン | PR #89 on `main` (Level 3) | PR #89 + PR #95 | 推奨（結合パース + 葉 ERB マップ + PR #95） |
| --- | --- | --- | --- |
| ERB `<%#` | `:keyword` | `:keyword` | `:keyword` |
| ERB コメント本文 | **`nil`（消失）** | `:comment` | `:comment` |
| ERB `%>` | `:keyword` | `:keyword` | `:keyword` |
| Ruby `if` | `:keyword` | `:keyword` | `:keyword` |
| Ruby `@user` | `:variable` | `:variable` | `:variable` |
| HTML タグ `a`（開始） | **`nil`（`:property` 無効）** | `:property` | `:property` |
| HTML 属性 `href` | **`nil`（`:property` 無効）** | `:property` | `:property` |
| HTML 属性 `class` | **`:string`（誤パース）** | **`:string`（誤パース）** | `:property` |
| HTML 本文 `こんにちは` | **`nil`（ERROR 化）** | **`nil`（ERROR 化）** | `:string` |
| HTML タグ `a`（終了） | **`nil`（`:property` 無効）** | `:property` | `:property` |
| Ruby `else` | **`:variable`（誤パース）** | **`:variable`（誤パース）** | `:keyword` |
| HTML タグ `p` | **`nil`（`:property` 無効）** | `:property` | `:property` |
| HTML 本文 `Guest` | `:string` | `:string` | `:string` |
| Ruby `end` | **`:variable`（誤パース）** | **`:variable`（誤パース）** | `:keyword` |

さらにギャップ跨ぎケース `<div class="a <%= extra %> b">link</a>\n<!-- hello <%= name %> -->\n` に対する range クリップ結果も、`"a "` `:string` → `"<%="` `:keyword` → `"extra"` `:variable` → `"%>"` `:keyword` → `" b"` `:string`、および `"<!-- hello "` `:comment` → `"<%="` `:keyword` → `"name"` `:variable` → `"%>"` `:keyword` → `" -->"` `:comment` と破綻なく塗られることを確認した。

### 4.3 `InjectionMaps` エントリとエンジン拡張の案

S1（PR #86）の単純なエントリ構造を壊さず、S2（Ruby heredoc）とも後方互換を保つ最小拡張案:

```ruby
# lib/textbringer/tree_sitter/injection_maps/embedded_template.rb
EMBEDDED_TEMPLATE = [
  { node_type: :directive,        content: :code,    language: :ruby, combine: :join_newline },
  { node_type: :output_directive, content: :code,    language: :ruby, combine: :join_newline },
  { node_type: :content,          content: :content, language: :html, combine: :ranges }
].freeze
```

エンジンの処理フロー（`highlight_injections`）:

1. `walk_for_injections` でホスト木を走査し、一致した `(host_node, content_node, language, combine)` を収集する。
   - `entry[:content] == entry[:node_type]` の場合は `host_node` 自身を `content_node` とする（PR #89 の self-injection）。
2. `combine` 未指定（`nil` / `false`）のマッチは従来どおり S1 の `highlight_single_injection` で個別に処理する（S2 Ruby heredoc に影響なし）。
3. `combine: :ranges` のマッチは `language` ごとにまとめ、`content_node` 列から `TreeSitter::Range` 配列を構築して `parser.included_ranges = ranges` で 1 回パース（`ensure` で `parser.included_ranges = []` に戻す）し、得られた木を `content_node` の `[start_byte, end_byte]` 範囲にクリップしながら塗る。
   - `FakeNode` を使う単体テストでは `start_point` / `end_point` を持たない場合があるため、`parser.respond_to?(:included_ranges=)` かつノードが point を持つときだけ `included_ranges=` を使い、テスト用ダミーや未対応時はフォールバックできる構造にするとテストも書きやすい。
4. `combine: :join_newline` のマッチは `language` ごとにまとめ、各 `content_node` のバイトスライスを `"\n"` で連結して 1 回パースし、セグメント対応表で元バッファのバイト位置へ戻して塗る。
   - **重要**: `directive` と `output_directive` の両方が同じ `language: :ruby, combine: :join_newline` を持つため、**エントリ別ではなく `(language, combine)` ごとにグルーピング**する。これにより `<% if @user %><%= @user.name %><% end %>` のように `directive` と `output_directive` が混在しても出現順の 1 本の Ruby ソースとして繋がる。

### 4.4 `NodeMaps::EMBEDDED_TEMPLATE` の設計

```ruby
EMBEDDED_TEMPLATE_FEATURES = {
  comment: %i[comment],
  keyword: %i[
    <%
    <%=
    <%==
    <%|=
    <%|==
    <%_
    <%|
    <%-
    <%%
    <%#
    <%graphql
    %>
    -%>
    _%>
    %%>
    =%>
  ]
}.freeze
```

PR #89 からの変更点:
- `comment_directive` を削除（flat highlight model でのコメント本文消失を防ぐ）。
- 実 grammar に存在する `<%|=`、`<%|==`、`<%graphql` を追加（全 16 個の `:anonymous` シンボルを網羅）。

### 4.5 非 HTML の ERB（`.yml.erb` / `.sql.erb` / `.js.erb` 等）と `.rhtml`

- **`.rhtml`**: Rails 旧世代ファイル。`LANGUAGE_FILE_PATTERNS` を `/\.(erb|rhtml)$/i` にするか `/\.erb$/i` のみにするかは好みだが、害はなく追加コストもゼロ。
- **非 HTML の ERB**: `database.yml.erb` のような非 HTML ファイルを `:html` 固定でパースすると、HTML パーサーは全テキストを単一の `text` ノードとして解釈し、YAML 部分がすべて `:string`（シアン）になることを実測で確認した（クラッシュはしない）。
  - 複合拡張子（`foo.yml.erb` → `:yaml`、`foo.sql.erb` → `:sql`、`foo.js.erb` → `:javascript` 等）から動的解決するには、S1 の `resolve_injection_language` に `buffer`（または `file_name`）を渡す拡張が必要になる。
  - #80 のスコープは `.erb` / `.html.erb` の HTML + Ruby なので、S3 では `:html` 固定にとどめ、複合拡張子対応は別 issue に切るのが妥当。

### 4.6 S4 キャッシュ（PR #91）との整合

結合パースにすると、1 つの ERB バッファで生成されるインジェクション木は最大 2 個（HTML 1 本 + Ruby 1 本）になる。
- `:join_newline` のキャッシュキー: `[:ruby, joined_text.hash]`（既存の `[language, text.hash]` と完全に同型）。
- `:ranges` のキャッシュキー: `[:html, [source.hash, ranges_signature].hash]`（`ranges_signature` は `content_nodes` の `[start_byte, end_byte]` 配列。ERB タグ位置が変われば確実にミスする）。
- LRU 上限 10 でも ERB 1 ファイルあたり 2 エントリしか消費しないため、ノード単位パース時に起きていた 10 タグ超でのキャッシュスラッシングが解消する。

---

## 5. 推奨マージ順と #80 外で見つかったこと

### 推奨する進め方・順序

1. **PR #95（#88: `:property` を既定レベル 3 へ＋`visit_node` 修正）**: これが入らないと既定設定で ERB 内の HTML タグ名が塗られず、#80 の受け入れ条件を満たせない。
2. **`TreeSitter::Language.load` の `.tr("-", "_")` 修正＋`LanguageAliases` への `embedded-template` エイリアス追加**: 独立した小 PR か S1（PR #86）の前段に置くと、#74（doctor）や `NodeMapValidator` とも整合する。対象は `TreeSitterAdapter#get_parser`、`load_injected_parser`、`NodeMapValidator.available_node_types` の 3 箇所。
3. **S1（PR #86）→ S2（PR #87）**: `main`（v3.0.0）へ rebase / merge して取り込む。結合インジェクション（`combine: :ranges` / `:join_newline`）は S1 に入れるか S3 で追加する。
4. **S3（PR #89 のブランチへ修正 commit を積む）**: 結合パース・`node_maps/embedded_template.rb` 修正・実パーサーでの end-to-end テスト・`NodeMapValidator` テスト・`test_plugin_integration.rb` の実定数参照テストを追加。
5. **S4（PR #91 の調整）**: 結合パス（`:ranges` / `:join_newline`）にもキャッシュを効かせる。

### #80 の調査で見つかった周辺の不整合（未 issue 化）

- `README.md` の「Ready to Use (Prebuilt + Node Map Included)」に `embedded-template` が既に載っているが、`main` では NodeMap も Mode もロード対応も無い。
- `exe/textbringer-tree-sitter` の `generate_node_map` はハイフンをアンダースコアに置換して `register(:embedded_template, ...)` を出力する。`LanguageAliases` に `"embedded_template"` エイリアスが無い現行 `main` では、生成ファイルが `:"embedded-template"` と紐づかない。
- `test/textbringer/tree_sitter/test_node_map_validator.rb` の `NodeMapValidator.available_node_types` も `Language.load(language_name.to_s, lib_path)` とハイフンを変換していないため、`embedded-template` の NodeMap 検証に使えない。
- `.github/workflows/ci.yml` はパーサーを導入しないため、実パーサー依存テストは CI 上では skip になる（ローカルで `textbringer-tree-sitter get embedded-template html ruby` または `get-all` した環境でのみ走る）。

---

## 6. 検証したこと・検証していないこと

### 検証したこと

- `bundle exec rake test`（`main` `2eb4c04`、Ruby 4.0.10、Textbringer 28、`ruby_tree_sitter` 2.1.1）: 145 runs, 834 assertions, 0 failures, 0 errors, 0 skips。
- `git merge-tree origin/main origin/feat/injection-s3-erb` の仮マージツリーで `bundle exec rake test`: コンフリクトなし、179 runs, 889 assertions, 0 failures, 0 errors, 0 skips。
- ローカル `~/.textbringer/parsers/darwin-arm64/libtree-sitter-{embedded-template,html,ruby}.dylib` の実ロード、シンボル確認（`nm -gU`）、ABI バージョン確認（いずれも 14）、`embedded-template` の全 30 シンボルダンプ。
- `TreeSitter::Parser#included_ranges=` と `TreeSitter::Range` の実動作・リセット動作（`included_ranges = []`）の確認。
- 実パーサーによる AST ダンプと `Window#redisplay` モデルの face 再生比較（基本 ERB、全 delimiter・コメント・`<%graphql`、タグ/属性分断 HTML、制御構造分断 Ruby、`<% # comment %>`、日本語マルチバイト、`.yml.erb`）。
- Textbringer 28 実機での `Mode.list`・`file_name_pattern` 照合・`commands/files.rb` のモード選択実装確認。
- CLI `TextbringerTreeSitterCLI.guess_face` の全シンボル出力確認と `generate_node_map` のコード確認。

### 検証していないこと

- `txtb` バイナリを端末上で対話起動しての目視表示確認。
- Linux（`.so`）・x64 環境での `embedded-template` バイナリ実ロード。
- Faveod v5.6 tarball 内の `embedded-template` バイナリ差分（ローカルにあるのは導入済み dylib）。
- `bundle exec rubocop`（Gemfile / bundle に含まれていない）。
