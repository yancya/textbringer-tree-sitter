# #75 languages.yml の cookbook に載せる内容と PR #85 の書き直し点

- 対象: [#75](https://github.com/yancya/textbringer-tree-sitter/issues/75)、[PR #85](https://github.com/yancya/textbringer-tree-sitter/pull/85)（`docs/readme-cookbook`、`b5d74e9`）
- 比較した版: `main` の `2eb4c04`（v3.0.0）
- 確認日: 2026-12-31
- 環境: macOS（darwin-arm64）、Ruby 4.0.10、textbringer 28、ruby_tree_sitter 2.1.1（ABI 6〜15）
- 性質: README に載せる内容の調査と実機確認。README の変更、PR #85 への push、マージはしていない。

検証に使ったスクリプトは [75-verify/](75-verify/) にある。

## 結論

PR #85 の節は書き直しが要る。
例の `LuaMode` をそのまま使うと Enter と Tab がエラーになり、NodeMap の編集方針は実際の色付けと逆になっている。
流れ（`init`、YAML、`get`、NodeMap、Mode、トラブルシュート）と置き場所は PR #85 のままでよい。

進め方は、PR #85 を close せず、同じブランチに `main` を取り込んで書き直しの commit を積む案を勧める。
PR 番号、`Closes #75`、CI をそのまま使え、force push も要らない。

英語の README 本文はまだ書いていない。
#75 の受け入れ条件「全コマンドを文面どおりに実行」は、本文が決まってからもう一度通す必要がある。

## 題材に Lua を選ぶ理由

README の Custom Languages の例は Elixir と Zig だが、どちらも CLI に登録済みである。
Elixir は同梱 NodeMap があるので、`get` が生成を省く。
Zig の例は古い配布元（`maxxnino/tree-sitter-zig`）と仮の commit（`abc123`）を使っている。
Lua は CLI、NodeMap、プラグインのどこにも登録されていないので、parser の追加、NodeMap の生成、拡張子と Mode の関連付けを一通り説明できる。

上流の `tree-sitter-grammars/tree-sitter-lua` は、`main`（`2eb7203`）が ABI 15、v0.2.0（`99fc677`）が ABI 14 である。
どちらも `src/scanner.c` を持ち、`build_cmd` なしでビルドできた。

## README に載せる手順

### 1. 設定を書く

`textbringer-tree-sitter init` で `~/.textbringer/tree_sitter/languages.yml` を作る。
既存の設定は保持される。

簡易形は `main` の先頭を取得する。

```yaml
lua:
  repo: tree-sitter-grammars/tree-sitter-lua
```

詳細形は commit を固定する。
再現性があり、ABI の上限が 14 の環境でも試せるので、README ではこちらを先に載せる。

```yaml
lua:
  source: github
  repo: tree-sitter-grammars/tree-sitter-lua
  branch: main
  commit: "99fc677e6971c425e8d407f59c77ab897e585c92"
```

`repo` は必須で、`branch` の既定値は `main` である。
`commit` を指定すると通常の clone の後に checkout し、省略すると浅い clone になる。
`build_cmd` は自動判定で足りない場合だけ書く。
`build_cmd` の文字列はシェルで実行されるので、信頼できる設定だけを使うよう注意書きを添える。

ABI の説明は数字を固定せず、確認コマンドを示す。

```sh
ruby -rtree_sitter -e 'p TreeSitter::MIN_COMPATIBLE_LANGUAGE_VERSION, TreeSitter::LANGUAGE_VERSION'
```

### 2. 取得する

```sh
textbringer-tree-sitter list
textbringer-tree-sitter get lua
textbringer-tree-sitter list
```

User-defined Languages の `lua` が `[U][ ]` から `[U][✓]` に変わる。
`[✓]` はファイルの存在だけを示す。
NodeMap の生成に失敗しても、ライブラリは残ることがある。

`get` を再実行しても既存の NodeMap は保持される（"Keeping existing node map"）。
`generate-map lua` は編集済みの内容も上書きする。

### 3. NodeMap を調整する

生成される `~/.textbringer/tree_sitter/node_maps/lua.rb` には、編集が 2 つ要る。

1 つ目は予約語の追加である。
`guess_face` の正規表現に無い予約語が Unmapped に落ちる。

| | 簡易形（`main`、ABI 15） | 詳細形（`99fc677`、ABI 14） |
| --- | --- | --- |
| `keyword:` | `end return goto do while until if else for in function global nil false true or and not` | 左から `global` を除いたもの |
| `variable:` | `identifier variable_list variable_declaration implicit_variable_declaration variable` | 左から `implicit_variable_declaration` を除いたもの |
| Mapped / Unmapped | 32 / 40 | 30 / 40 |

Unmapped に落ちる予約語は、両版とも `repeat`、`then`、`elseif`、`local`、`break_statement` の 5 つだった。
`break` という名前のノードは無く、`break_statement` が `break` そのものを指す。
`local` だけを足すと、サンプルに `if ... then` を書いた時点で `then` の色が抜けるので、5 つとも足す。

README には、架空の例ではなく commit 固定版の実際の出力を載せる。
読み手は生成されたファイルと見比べるからである。
簡易形の出力は上流の更新で変わるので、「一覧は文法の版で変わる」と 1 文添える。

2 つ目はコンテナ（子を持つノード）の削除である。
生成直後の NodeMap には、名前に `variable`、`numeric`、`bracket`、`paren`、`call` を含むコンテナが 8 つ入る（`variable_list`、`variable_declaration`、`implicit_variable_declaration`、`variable`、`for_numeric_clause`、`bracket_index_expression`、`parenthesized_expression`、`function_call`）。
アダプターはマップされたコンテナの範囲全体に色を付けるが、Textbringer の色付けは「ここから付ける」「ここで消す」の印しか持たず、入れ子を覚えない。
そのため、コンテナの中で別の色の子が終わると、そこから先は無色になる。

`local count = 42` の行の face は、編集ごとに次のように変わった（レベル 3）。

| NodeMap | `local` | `count` | `42` |
| --- | --- | --- | --- |
| 生成直後 | variable | variable | number |
| `local` だけ足す | keyword | 無色 | number |
| 予約語 5 つを足す | keyword | 無色 | number |
| 予約語 5 つを足し、コンテナを外す | keyword | variable | number |

`function_call` を `function_name` に入れても関数名には色が付かない。
先頭の `identifier` が同じ位置で上書きするので、`print` は常に variable の色になる。

編集後の NodeMap は次の形になる（詳細形の出力から）。

```ruby
LUA_FEATURES = {
  keyword: %i[end return goto do while until if else for in function nil false true or and not
              local then elseif repeat break_statement],
  variable: %i[identifier],
  number: %i[number],
  comment: %i[comment_content comment],
  string: %i[string_content string],
}.freeze
```

`comment` と `string` は子と同じ face なので、色は途切れない。

README には仕組みを長く書かず、規則を 1 文だけ置く。

> Prefer leaf tokens. A mapped node that has children colors its whole span, and that color ends at the first child with a different face.

この「同じ face の葉が塗られない」挙動は [PR #95](https://github.com/yancya/textbringer-tree-sitter/pull/95) が直そうとしているものと同じ仕組みである。
#95 が入ると表の「無色」は変わる可能性があるので、cookbook の文面は #95 の採否の後で確定させる。

### 4. Mode を定義する

プラグインは起動時に `~/.textbringer/tree_sitter/node_maps/*.rb` を自動で読む。
`get` の最後に出る `require '...'` の案内は不要で、従っても害は無い。

Lua は `LANGUAGE_FILE_PATTERNS` にも `MODE_LANGUAGE_MAP` にも無いので、`~/.textbringer.rb` で Mode を定義する。
Textbringer はプラグインの後に `~/.textbringer.rb` を読む。

```ruby
class LuaMode < ProgrammingMode
  self.file_name_pattern = /\.lua\z/
  extend Textbringer::TreeSitterAdapter::ClassMethods
  use_tree_sitter :lua

  # ProgrammingMode binds Enter and Tab to indent_line; without this they raise an error.
  def indent_line
  end
end
```

`indent_line` は必須である。
無い Mode で Enter か Tab を押すと、txtb は "indent_line is not defined in the current mode" を出し、改行もできない。
書き方は README の既存の Custom Modes と同じトップレベルの定義に揃える。
`module Textbringer` で囲む形でも動いた。

## 既存の README との整合

| 点 | 現状 | 推奨 |
| --- | --- | --- |
| 言語 | README は全文英語 | 英語で書く |
| 置き場所 | Custom Languages は `### 1.` から `### 4.` | `### 4.` の後に `### Worked Example: Adding Lua` を置く（PR #85 と同じ） |
| 既存の YAML 例 | `elixir` と `zig` は登録済みの言語 | 書式の見本として残し、「どちらも登録済み。通しの例は下を見よ」と 1 文足す。`init` のテンプレートはコードなので触らない |
| リンク | #75 の受け入れ条件に「既存の節からリンク」がある | Custom Node Mappings、Supported Languages の "Node Map Not Included"、Custom Modes からリンクする |
| `doctor` | `main` に無い | 触れない。#84 が先に入ったら足す |

## PR #85 の問題

| 問題 | 根拠 |
| --- | --- |
| `LuaMode` に `indent_line` が無い | 本物の txtb で Enter と Tab がエラーになった |
| コンテナのノード（`assignment_statement`、`function_declaration`）を face に移すよう勧めている | 上の表の結果と逆 |
| ABI を「6 through 14」と書くが、例の `branch: main` は ABI 15 | 例のとおりに実行すると説明と食い違う |
| `textbringer-tree-sitter doctor` に触れる | `main` の CLI に `doctor` は無い |
| 抜粋のパスが `lib/textbringer/tree_sitter/node_maps/lua.rb` | 実際の生成先は `~/.textbringer/tree_sitter/node_maps/lua.rb` |
| `require "~/..."` を案内 | 動くが不要 |
| 他の節からのリンクと詳細形の例が無い | #75 の受け入れ条件に対して不足 |

`require "~/..."` は `LoadError` にならない。
Ruby の `require` は先頭の `~` を展開する（空の HOME に置いたファイルで確認した）。
この行は「壊れている」のではなく「不要」である。

PR #85 は draft ではなく、`main` から 7 コミット遅れている。
GitHub 上は `MERGEABLE` で、変更は README への 96 行の追加だけである。

| 案 | 内容 | 評価 |
| --- | --- | --- |
| A（推奨） | `docs/readme-cookbook` に `main` を取り込み、節を書き直す commit を積む | PR 番号、`Closes #75`、CI がそのまま使える |
| B | #85 を close し、新しいブランチで作り直す | 履歴はきれいになるが、得るものが少ない |
| C | #85 をそのままマージし、後から直す | Enter でエラーになる例が README に載る |

## トラブルシュートに載せる項目

- 一覧に出ない場合は、YAML のトップレベルがマッピングになっているか見る。構文エラーは設定全体を、`repo` の欠落や未知の `source` は該当の項目だけを無効にする。
- キーは小文字の正規名にする。`get` は小文字化と別名の変換をした後に最初の一致を使うので、`rb` のような別名のキーは同梱の `ruby` に負ける。大文字を含むキー（`Lua:`）は、大文字と小文字を区別するファイルシステムでライブラリ名が食い違う。
- clone やビルドに失敗したら、`TEXTBRINGER_TREE_SITTER_NO_DOWNLOAD`、`branch`、`commit`、Git、cc を確かめる。この環境変数は値ではなく設定の有無で判定されるので、`0` や空文字でもダウンロードが止まる。clone と checkout の失敗は短いエラー行しか出ない。ビルドの失敗はコンパイラの出力が出る。
- 色が付かない場合、ABI の不一致やロードの失敗は実行時に握りつぶされ、無音で通常の表示に戻る。`TEXTBRINGER_TREE_SITTER_DEBUG=1` のログ、`LuaMode.tree_sitter_enabled?`、`CONFIG[:syntax_highlight]`、ハイライトレベルの順に確かめる。

2 番目と 3 番目の細部はコードを読んで確かめたもので、実行はしていない。

## 実機確認の手順と結果

### 先に知っておく落とし穴

1. checkout の中で `bundle exec txtb` は使えない。Bundler が gemspec を読むときに `Textbringer::TreeSitter` が先にでき、その後の `require "tree_sitter"` が `uninitialized constant TreeSitter::Tree` で落ちる。txtb と同じ読み込み順の `ruby -e` で再現した（`bundle exec txtb` そのものは実行していない）。
2. `-Ilib` では txtb が読むプラグインを選べない。txtb は `Gem.find_latest_files` でインストール済みの gem だけを探すので、古い版が入っているとそちらが動く。
3. `gem install` は拡張のビルドで parser を自動ダウンロードする。検証用に入れるときは HOME を空にし、`TEXTBRINGER_TREE_SITTER_NO_DOWNLOAD=1` を付ける。`get` のときは外す。

### 手順

`$S` は作業用の空ディレクトリ、`$D` は既定の gem ディレクトリである。

```sh
# 1. checkout から gem を作り、作業用の場所だけに入れる
gem build textbringer-tree-sitter.gemspec -o $S/tts.gem
HOME=$S/home-install TEXTBRINGER_TREE_SITTER_NO_DOWNLOAD=1 \
  gem install --install-dir $S/gems --ignore-dependencies --no-document $S/tts.gem

# 2. 空の HOME で README のコマンドを順に実行する（簡易形と詳細形で HOME を分ける）
export GEM_PATH=$S/gems:$D
HOME=$S/home-pinned $S/gems/bin/textbringer-tree-sitter init
#   languages.yml に lua の項目を足す
HOME=$S/home-pinned $S/gems/bin/textbringer-tree-sitter list
HOME=$S/home-pinned $S/gems/bin/textbringer-tree-sitter get lua
HOME=$S/home-pinned $S/gems/bin/textbringer-tree-sitter get lua   # 2 回目は Keeping existing node map

# 3. NodeMap を編集し、$S/home-pinned/.textbringer.rb に LuaMode を書く

# 4. 色を確かめる
HOME=$S/home-pinned ruby -Ilib docs/investigations/75-verify/sim.rb sample.lua     # face の単位（端末なし）
ruby docs/investigations/75-verify/pty_txtb.rb $S/home-pinned $S/gems:$D sample.lua       # 本物の txtb を pty で起動
ruby docs/investigations/75-verify/pty_txtb.rb $S/home-pinned $S/gems:$D sample.lua '\r'  # Enter でエラーが出ないこと

# 5. bundle exec rake test
```

実際の確認では、2 でインストールした実行ファイルではなく `bundle exec ruby -Ilib exe/textbringer-tree-sitter` を使った。
コードは同じ checkout のものである。

### 結果

| 確認 | 結果 |
| --- | --- |
| `init`、`list`、`path`、`get lua`（簡易形と詳細形） | すべて終了値 0。`[U][ ]` が `[U][✓]` に変わった |
| ビルド | どちらも `build_cmd` なしで `libtree-sitter-lua.dylib` ができた |
| 2 回目の `get lua` | "already installed"、"Keeping existing node map" |
| txtb で `.lua` を開く | モード行が `(Lua)`。コメント、文字列、予約語、識別子に色が付いた |
| この文書の NodeMap と Mode | そのまま書いて txtb で開いた。`local` が keyword、`count` が variable の色になり、Enter と Tab でエラーは出なかった |
| PR #85 の Mode | Enter と Tab でエラーになった |
| `bundle exec rake test` | 145 runs、0 failures（2026-12-31 にこのブランチでも再実行して同じ結果） |

txtb の既定テーマでは、数値と識別子が同じ色番号で出る。
数値に face が付いたかどうかは画面の色では区別できないので、`sim.rb` の出力で確かめた。

## 確認していないこと

- 英語の README の文面。
- Linux（`.so`）でのビルドと読み込み。
- ruby_tree_sitter 2.0.x で ABI 15 の parser が読めないこと（詳細形を先に載せる理由の裏付け）。
- 人の目での端末の見た目。pty の出力から色を拾っただけである。

## cookbook の外で見つかった不具合

どれも issue は立てていない。

- `guess_face` に Lua の予約語（`local`、`then`、`elseif`、`repeat`）が無く、コンテナのノードも拾う。
- `get` の最後に出る「`require` を足せ」という案内と、AGENTS.md の「NodeMap の追加方法」の手順 3 が、自動読み込みの実装と合っていない。
- checkout で `bundle exec` すると `Textbringer::TreeSitter` が先にでき、txtb が落ちる。
