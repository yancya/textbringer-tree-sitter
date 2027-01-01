# AGENTS.md


## プロジェクト概要

Textbringer（Ruby製ターミナルエディタ）に Tree-sitter ベースのシンタックスハイライトを提供するプラグイン gem。textbringer-rouge の代替として、より正確な構文解析を実現する（特に Terraform/HCL で Rouge の lexer に問題があるため）。

## Textbringer とは

* Ruby 製の Emacs 風テキストエディタ
* コマンド名は `txtb`

## 開発コマンド

```bash
bundle install
bundle exec rake test
bundle exec ruby -Ilib:test test/test_*.rb  # 単一テスト
bundle exec rake build
bundle exec rubocop

# デバッグモード（/tmp/tree_sitter_debug.log に出力）
TEXTBRINGER_TREE_SITTER_DEBUG=1 textbringer
```

## CLI ツール

gem に同梱の `textbringer-tree-sitter` コマンドで parser 管理:

```bash
textbringer-tree-sitter list                # 利用可能な parser 一覧
textbringer-tree-sitter get <lang>          # parser ダウンロード/ビルド + node_map 自動生成
textbringer-tree-sitter get <lang> --no-map # node_map 生成をスキップ
textbringer-tree-sitter get-all             # Faveod prebuilt を一括インストール
textbringer-tree-sitter generate-map <lang> # 既存 parser から node_map 再生成
textbringer-tree-sitter path                # parser ディレクトリ表示
```

### Parser の配置場所

- `~/.textbringer/parsers/{platform}/` にインストールされる
- プラットフォーム例: `darwin-arm64`, `linux-x64`
- カスタムパスは `CONFIG[:tree_sitter_parser_dir]` で指定可能

### Parser の種類

- **Faveod prebuilt**: bash, c, c-sharp, cobol, embedded-template, groovy, haml, html, java, javascript, json, pascal, php, python, ruby, rust
- **ビルド必須**: hcl, yaml, go, typescript, tsx, sql, markdown (各リポジトリから clone & build)
- **Faveod の prebuilt があるのは `macos-arm64` と `linux-x64` だけ**（`Platform::FAVEOD_PREBUILT_PLATFORMS`）。それ以外（`linux-arm64`、`macos-x64`）では `get` / `get-all` が Faveod のリリースに添付された `parsers.toml` を読み、同じ ref のソースからビルドする。`gem install` はビルドせず案内だけ出す。手元で試すときは `RbConfig::CONFIG["host_os"]` / `["host_cpu"]` を書き換えてから `exe/textbringer-tree-sitter` を `load` すればプラットフォームを偽装できる（`test/test_faveod_source_fallback.rb` 参照）。偽装では拾えない問題もあるので、CLI やテストを触ったら Linux arm64 のコンテナ（`container run --arch arm64 ruby:3.4-slim`、手順は `docs/investigations/77-injection-milestone-review.md` の「再現の手順」）で `bundle exec rake test` を 1 回通す。tarball 経路のテストは `Platform.faveod_prebuilt?` を真に固定すること（固定しないと Linux arm64 でだけ落ちる）
- **`ruby_tree_sitter` 2.1.1 は `require "pathname"` なしで `Pathname()` を呼ぶ**。Bundler が `pathname` を読むので `bundle exec` とテストでは出ず、Ruby 4.0 は `Pathname` が組み込みなので手元でも出ない。gem から入れた CLI を Ruby 3.3 / 3.4 で動かしたときだけ落ちる。CLI は自分で `require "pathname"` している。Bundler 抜きの挙動を別プロセスで試すときは `RUBYOPT` に加えて `BUNDLER_SETUP` も消す（RubyGems が `BUNDLER_SETUP` を見て Bundler を読み込む）

## アーキテクチャ

### 構造

```
lib/
├── textbringer/
│   ├── tree_sitter_adapter.rb    # Window モンキーパッチ + ハイライト実装
│   ├── tree_sitter_config.rb     # Parser パス解決、Face 定義
│   └── tree_sitter/
│       ├── version.rb
│       ├── node_maps.rb          # NodeMap レジストリ
│       └── node_maps/            # デフォルト NodeMap 定義
│           ├── ruby.rb, hcl.rb, bash.rb, ...
└── textbringer_plugin.rb         # エントリポイント
exe/
└── textbringer-tree-sitter       # CLI tool（parser 管理）
```

### 主要コンポーネント

- **TreeSitterAdapter**:
  - Window#highlight をモンキーパッチして `custom_highlight` に差し替え
  - Mode クラスに `use_tree_sitter(:lang)` を提供（prepend で注入）
  - Emacs 風 4 段階ハイライトレベル制御（HIGHLIGHT_LEVELS）

- **TreeSitterConfig**:
  - プラットフォーム検出（darwin-arm64, linux-x64 等）
  - Parser パス解決（CONFIG → ~/.textbringer/parsers → gem内 の優先順）
  - デフォルト Face 定義（comment, string, keyword, ...）

- **NodeMaps**:
  - 言語ごとの `node_type → face` マッピング辞書
  - `register(:lang, mapping)` でレジストリに登録
  - ユーザーカスタム NodeMap は `~/.textbringer/tree_sitter/node_maps/` に配置

### 依存関係

- `ruby_tree_sitter` (~> 2.0) - LANGUAGE_VERSION 6-14 対応
- `textbringer` (>= 1.0)

### カスタマイズ設定（~/.textbringer.rb）

```ruby
# ハイライトレベル (1-4, default: 3)
CONFIG[:tree_sitter_highlight_level] = 4

# 個別 feature 選択（レベルより優先）
CONFIG[:tree_sitter_enabled_features] = [:comment, :string, :keyword]

# カスタム parser ディレクトリ
CONFIG[:tree_sitter_parser_dir] = "/path/to/parsers"

# 特定のモードで Tree-sitter ハイライトを無効化
RubyMode.tree_sitter_enabled = false

# 再度有効化も可能
RubyMode.tree_sitter_enabled = true

# カスタム NodeMap 読み込み
require "~/.textbringer/tree_sitter/node_maps/mylang.rb"
```

## NodeMap の追加方法

新しい言語をサポートする手順:

1. **Parser インストール**
   ```bash
   textbringer-tree-sitter get <lang>  # 自動で node_map も生成される
   ```

2. **生成された NodeMap を確認・編集**
   - `~/.textbringer/tree_sitter/node_maps/<lang>.rb` に生成される
   - ヒューリスティックで推測されたマッピングをレビュー
   - コメント化された unmapped nodes を必要に応じて追加

3. **~/.textbringer.rb で読み込み**
   ```ruby
   require "~/.textbringer/tree_sitter/node_maps/<lang>.rb"
   ```

4. **gem にコントリビュート**（オプション）
   - `lib/textbringer/tree_sitter/node_maps/<lang>.rb` に配置
   - デフォルト NodeMap として同梱

## Tree-sitter Parser の互換性

### LANGUAGE_VERSION

ruby_tree_sitter 2.0.0 は **LANGUAGE_VERSION 6-14** をサポート。

ビルド前に互換性確認:
```bash
grep LANGUAGE_VERSION src/parser.c | head -1
```

### 手動ビルド例（HCL）

CLI tool 使わずビルドする場合:

```bash
git clone https://github.com/mitchellh/tree-sitter-hcl.git
cd tree-sitter-hcl
c++ -shared -fPIC -O2 -std=c++14 -Isrc src/parser.c src/scanner.cc -o libtree-sitter-hcl.dylib
cp libtree-sitter-hcl.dylib ~/.textbringer/parsers/darwin-arm64/
```

## リリース手順

1. `lib/textbringer/tree_sitter/version.rb` のバージョンを更新
2. PR を作成してマージ
3. main でタグを打つ（`git tag vX.Y.Z && git push origin vX.Y.Z`）
4. **gem push は GitHub Actions が自動で行う**（手動で `gem push` する必要はない）
5. GitHub Release のリリースノートを整備する（CI が自動作成するが、内容は手動で書き換える）
   - **リリースノートは英語で統一すること**

## 参考実装

- [textbringer-rouge](https://github.com/yancya/textbringer-rouge) - Window モンキーパッチの実装パターン
- [Faveod/tree-sitter-parsers](https://github.com/Faveod/tree-sitter-parsers) - prebuilt parsers の配布元

## ハイライト実装の注意点（セッション知見）

- **Textbringer のハイライトはフラットモデル**。`HighlightContext#highlight` は `highlight_on[start] = face` / `highlight_off[end] = true` を立てるだけで、`Window#redisplay` は off を見たら色を消す。入れ子の範囲はスタックされないので、**内側の範囲が終わると外側の色も消える**（外側は再開しない）。
- そのため `visit_node` の「親と同じ face の子は yield しない」重複抑止は、親の範囲がまだ生きている間しか成り立たない。別 face の兄弟が塗られた後のリーフは自前で塗る必要がある（#88。HTML の `tag_name` / `attribute_name` が 267/267 個塗られていなかった）。
- NodeMap の `:property` には `document` / `program` / `element` のようなコンテナノードが大量に入っている。コンテナは「開始位置から最初の別 face の子が終わるまで」しか塗られないので、未マップの括弧などに色がにじむ（サンプル実測でインクの 0.1〜2.8%）。face をレベルに足すときは実バッファでの見た目を確認すること。
- 見た目の検証は、テストの `painted_faces` ヘルパー（on/off を `redisplay` と同じ順で再生してバイトごとの face を返す）を使うと `node_type_to_face` だけのテストでは見えない不具合を拾える。

## Language injection の注意点（セッション知見）

- 実装は `lib/textbringer/tree_sitter/injection_maps.rb`（レジストリ）、`injection_maps/{ruby,embedded_template}.rb`（同梱の規則）、`tree_sitter_adapter.rb` の `highlight_injections` 以下。`CONFIG[:tree_sitter_injection] = false` で全体を止められる。
- 経路が 2 つある。heredoc は `highlight_single_injection`（`visit_node` で入れ物のノードも塗る）、ERB は `combine` 付きの経路（葉だけを塗る）。同じ HTML でも塗られ方が違うので、片方を直したらもう片方も実バッファで確かめること。
- 注入したトークンの後ろはホスト側の色に戻らない（フラットモデル）。heredoc の閉じ tag が無色になるのはこのため。
- 実パーサーを使う結合テストは CI では skip される（`ci.yml` がパーサーを入れない）。注入まわりを触ったら、パーサーのある手元で `bundle exec rake test` が skip 0 で通ることを確かめる。
- 端末での見た目は、本物の `txtb` を pty で起動する `docs/investigations/75-verify/pty_txtb.rb` で確かめられる。手順と入力は `docs/investigations/77-injection-milestone-review.md` の「再現の手順」にある。
- マイルストーン全体の照合と残ギャップは同じ文書にまとめてある。
