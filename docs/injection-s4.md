# Injection S4 で再解析を省ける範囲

[#81](https://github.com/yancya/textbringer-tree-sitter/issues/81) の「変更がなければ次の描画で再解析ゼロ」は、対象の木がすべてキャッシュに残る場合に保証する。
異なる SQL を50件含む Ruby ファイルを基準に、プロセス全体で直近64件を保持する案を推奨する。
64件はこの例を収める初期値で、最適値は未検証。

## どこで木を再利用するか

[main のアダプター](https://github.com/yancya/textbringer-tree-sitter/blob/2eb4c04/lib/textbringer/tree_sitter_adapter.rb) はホストの木だけを扱う。
モードごとの `@tree_cache` はバッファ ID をキーに最大10件を保持し、言語と本文ハッシュが一致すると古い木を `parse_string` に渡す。
埋め込み側ではヒット時にこの呼び出し自体を省く。

[既存の S4 実装 #91](https://github.com/yancya/textbringer-tree-sitter/pull/91) は ERB 対応の #89 を土台に、単一の内容ノードを切り出す。
一方、[S1 と S2 をまとめた #98](https://github.com/yancya/textbringer-tree-sitter/blob/39776dd/lib/textbringer/tree_sitter_adapter.rb) は式展開を含む複数の断片を結合する。
S1 と S2 の統合後、`highlight_single_injection` でパーサーに渡す文字列が確定した直後に検索する。
ERB の統合は前提にしない。

- キーは `[LanguageAliases.to_sym(language), text.freeze]` とする。新規に組み立てた文字列を使い、Ruby の Hash にハッシュ計算と内容比較を任せる。`text.hash` の整数だけを保存すると衝突時に別の木を返しうる。
- 値は読み取り専用の木だけにする。#98 の式展開を同じバイト数の `x` で覆った結果が等しければ木を共有できる。展開部分の除外範囲、開始位置、NodeMap、Face は毎回取り直し、`base_pos + span_start` を加算して描画する。
- 共有 Hash でヒット時に削除して末尾へ入れ直す。ミス時は `parse_string(nil, text)` が木を返した場合だけ挿入し、65件目で先頭を追い出す。編集前の木も追い出すまでは undo で使える。パーサーの交換時には共有キャッシュをクリアする。
- 共有の前提は単一の描画スレッドと、同じ言語に同じ文法を使うこと。モードごとの上限ではバッファ数に比例して保持件数が増えうる。共有すると別バッファの描画でも追い出しが起き、閉じたバッファの本文も残りうる。件数上限では本文とネイティブの木の総バイト数を保証できない。巨大な本文を対象外にする場合は、別途サイズの基準とゼロ保証の例外を決める。

## 性能の回帰をどう検出するか

`highlight` の冒頭でモードの `last_injected_parse_count` をゼロに戻し、埋め込みの `parse_string` 直前だけ加算する。
早期 return でも前回の値を残さず、失敗した試行は数える。
CI では各テスト前後に共有キャッシュを空にし、偽パーサーの実呼び出し数とも照合する。

| 入力と操作 | 期待する結果 |
| --- | --- |
| 異なる50件を同じ順で2回描画し、1件だけ新しい内容に編集 | 50 → 0 → 1 回。ヒット時も色と範囲が一致 |
| 同じ本文を別位置に複製し、先頭に日本語を挿入 | 初回1回、移動後0回。バイト位置は移動先に一致 |
| 同じ本文を別言語で描画、または同じマスク結果で式展開の位置だけ変更 | 別言語で1回、同じキーで0回。現在の展開範囲には塗らない |
| 無効化、パーサー欠落、パースが nil を返した後の再試行 | 前二者は0回でホスト描画を維持。nil は次回も試行 |
| 複数モードで64種類を投入し、先頭を再参照して65種類目を追加 | 共有で64件。先頭はヒットし、元の2番目はミス |

[#91 の上限テスト](https://github.com/yancya/textbringer-tree-sitter/blob/e19b8d4/test/test_tree_sitter_injection.rb) は空白だけの source を使うため、`kw0` から `kw19` までの長さに対応する空白3個と4個しか渡らない。
テストでは実際に異なる本文を source に埋め込み、追い出されたキーまで検査する。

## 実測値

macOS arm64、Ruby 4.0.10、実際の Ruby と SQL のパーサー、テスト用 Window で測定した。
#91 の e19b8d4 と、その検索と保存だけを共有64件に差し替えた試作を比べた。
パーサーとホストの木を準備し、埋め込みの木だけを空にして連続2回描画する。
各欄は21組の描画時間の中央値（ms）と、括弧内に SQL の解析回数を示す。

| 本文の種類 / 領域数 | #91 初回 | #91 再描画 | 試作 初回 | 試作 再描画 |
| --- | ---: | ---: | ---: | ---: |
| 1 / 50 | 4.132 (1) | 4.411 (0) | 4.040 (1) | 4.204 (0) |
| 10 / 50 | 4.205 (10) | 4.312 (0) | 5.009 (10) | 4.539 (0) |
| 11 / 50 | 4.609 (50) | 4.621 (44) | 4.543 (11) | 4.467 (0) |
| 50 / 50 | 4.931 (50) | 4.849 (50) | 5.161 (50) | 4.429 (0) |
| 65 / 65 | 6.478 (65) | 6.223 (65) | 6.317 (65) | 6.411 (65) |

65種類を順に走査すると、次に使う木が直前に追い出され続ける。
一方、解析がゼロでも木の走査と描画は毎回残り、1種類では再描画のほうが遅い組もある。
CI の合否には解析回数と描画結果を使い、時間は参考値として記録する。

## 再現用スモーク

Ruby と SQL のパーサーを用意し、リポジトリのルートで実行する。
試作は正規化済みの SQL タグだけを扱う。
末尾の Minitest の 0 runs はテストヘルパーの自動起動による。

```sh
mkdir -p tmp/s4-e19b8d4
git archive e19b8d4 lib test | tar -x -C tmp/s4-e19b8d4
sed -n '/^```ruby$/,/^```$/p' docs/injection-s4.md | sed '1d;$d' | bundle exec ruby -C tmp/s4-e19b8d4 -Ilib -
```

```ruby
require "tree_sitter"
require_relative "test/test_helper"
require "textbringer/tree_sitter_adapter"

Textbringer::Window.has_colors = true
Textbringer::TreeSitterConfig.define_default_faces
mode_class = Class.new(Textbringer::Mode) do
  extend Textbringer::TreeSitterAdapter::ClassMethods
  use_tree_sitter(:ruby)
end

module TrialCache
  CACHE = {}

  def get_cached_injected_tree(language, text)
    key = [language, text.freeze]
    tree = CACHE.delete(key)
    CACHE[key] = tree if tree
  end

  def cache_injected_tree(language, text, tree)
    CACHE[[language, text.freeze]] = tree
    CACHE.shift if CACHE.size > 64
  end
end

[false, true].each do |trial|
  mode_class.prepend(TrialCache) if trial
  [1, 10, 11, 50, 65].each do |distinct|
    buffer = Textbringer::MockBuffer.new
    buffer.mode = mode = mode_class.new
    window = Textbringer::Window.new(buffer)
    buffer.content = Array.new([50, distinct].max) do |i|
      "q = <<~SQL\n  SELECT * FROM users WHERE id = #{i % distinct}\nSQL\n"
    end.join
    sql = mode.send(:get_injected_parser, :sql) or abort "missing SQL parser"
    calls = 0
    parse = sql.method(:parse_string)
    sql.define_singleton_method(:parse_string) { |*args| calls += 1; parse.call(*args) }
    window.highlight
    abort "no injection" if calls.zero?
    samples = Array.new(21) do
      TrialCache::CACHE.clear
      mode.instance_variable_set(:@injected_tree_cache, {})
      Array.new(2) do
        calls = 0
        start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        window.highlight
        [(Process.clock_gettime(Process::CLOCK_MONOTONIC) - start) * 1000, calls]
      end
    end
    results = samples.transpose.map do |pass|
      times, counts = pass.transpose
      format("%.3f ms (%s)", times.sort[10], counts.uniq.join(","))
    end
    puts "#{trial ? 'trial' : 'original'} #{distinct}: #{results.join(' → ')}"
  end
end
```
