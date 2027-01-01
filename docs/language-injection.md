# Language injection

Language injection highlights code that is embedded in another language: SQL in a Ruby heredoc,
or Ruby and HTML in an ERB template.

It is on by default. Nothing needs to be configured beyond installing the parsers.

| Feature | Available since |
| --- | --- |
| Ruby heredocs | 3.1.0 |
| ERB | 3.2.0 |

## Ruby heredocs

A heredoc is highlighted in the language named by its tag:

```ruby
query = <<~SQL
  SELECT name FROM users WHERE id = #{id}
SQL
```

The embedded language needs its parser and a node map. For the languages bundled with the gem,
installing the parser is enough:

```bash
textbringer-tree-sitter get sql
```

Restart Textbringer after installing a parser. A running editor does not pick it up.

### Which tags are recognized

- The tag is matched to a language name without regard to case. `SQL`, `sql` and `Sql` all mean `sql`.
- Aliases work: `JS` is `javascript`, `RB` is `ruby`, `PY` is `python`, `TS` is `typescript`.
- `<<SQL`, `<<-SQL`, `<<~SQL` and the quoted form `<<~'SQL'` behave the same.
- The tag must be the language name itself. `SQL_QUERY` is not read as `sql`.
  To map your own tags, see [Custom rules](#custom-rules).
- A tag with no installed parser, such as `EOS`, keeps the plain string color.

### Interpolation

`#{...}` keeps its Ruby highlighting. The text around it is parsed as one piece of the embedded
language, so keywords after an interpolation are still recognized.

## ERB

`.erb` files are highlighted as Ruby inside the tags and HTML outside them:

```erb
<a href="<%= user.url %>" class="<%= cls %>">
  <% if user.admin? %>
    <b><%= user.name %></b>
  <% else %>
    <%= user.name %>
  <% end %>
</a>
```

ERB needs three parsers. `ruby` is installed with the gem; install the other two:

```bash
textbringer-tree-sitter get embedded-template
textbringer-tree-sitter get html
```

- Ruby code is read across tags, so `if` / `else` / `end` in separate tags are highlighted as keywords.
- HTML is read across tags, so a tag or attribute that is split by `<%= %>` stays intact.
- `<%# ... %>` is a comment.
- `<%graphql ... %>` is not highlighted as Ruby.
- Without the `html` parser, the Ruby parts are still highlighted.
- The text outside the tags is always read as HTML. See [Limits](#limits).

## Turning it off

```ruby
# ~/.textbringer.rb
CONFIG[:tree_sitter_injection] = false
```

Heredocs go back to the plain string color. In ERB, only the tag delimiters and comments stay highlighted.

## Highlight level

Embedded code follows the same `CONFIG[:tree_sitter_highlight_level]` and
`CONFIG[:tree_sitter_enabled_features]` as the rest of the buffer.
At level 1, for example, SQL keywords in a heredoc are not highlighted.

## Custom rules

A rule says which node of the host language holds embedded code, and in which language.
Register rules in `~/.textbringer.rb`:

```ruby
Textbringer::TreeSitter::InjectionMaps.register(:ruby, [
  { node_type: :heredoc_body, content: :heredoc_content, language: :sql }
])
```

This example highlights every heredoc as SQL, whatever its tag.

| Key | Value |
| --- | --- |
| `node_type` | The host node to look for. |
| `content` | The type of its direct children that hold the embedded code. Use the same value as `node_type` when the node itself is the embedded code. |
| `language` | A Symbol, or a Proc that receives the host node and the buffer text and returns a Symbol or `nil`. `nil` means no injection for that node. |
| `combine` | Optional. Parses all matches in the buffer as one document. `:ranges` keeps the text between matches out of the parse; `:join_newline` joins the matches with newlines. |

- A rule replaces the bundled rule for the same `node_type`. Bundled rules for other node types stay.
- Calling `register` again for the same language replaces your earlier rules for that language.
- `InjectionMaps.clear` removes your rules and keeps the bundled ones.

### Mapping your own heredoc tags

To add tags and keep the default behavior for the rest, call the bundled resolver from your Proc:

```ruby
maps = Textbringer::TreeSitter::InjectionMaps
my_tags = { query: :sql, payload: :json }

maps.register(:ruby, [
  {
    node_type: :heredoc_body,
    content: :heredoc_content,
    language: lambda { |node, source|
      tag = maps::RUBY_HEREDOC_LANGUAGE_RESOLVER.call(node, source)
      my_tags.fetch(tag, tag)
    }
  }
])
```

`<<~QUERY` is now highlighted as SQL, and `<<~HTML` still as HTML.

### Rules for another host language

Rules work for any host language that has a parser and a node map. Find the node types with the
language's `node-types.json` or its playground, as in the README's
[Lua walkthrough](../README.md#worked-example-adding-lua).

## Limits

- Injection is one level deep. A SQL heredoc inside an ERB tag is highlighted as a Ruby string.
- `content` matches direct children of the host node only.
- The embedded language needs a node map. A parser alone is not enough.
- In ERB, the text outside the tags is always read as HTML, whatever the file name.
  In `database.yml.erb`, the YAML is not highlighted as YAML.

## Known issues

Both have been present since 3.1.0.

- The closing tag of a heredoc loses the string color when the heredoc does not end with `#{...}`.
  The opening tag keeps it.
- HTML and JSON in a heredoc are colored more coarsely than in their own files.
  `<p class=` gets one color as a whole, and a tag whose attribute contains `#{...}` loses the color
  of its tag name and attribute name. In JSON, the opening `{` takes the color of the keys. SQL is not affected.

## Caching

Since 3.2.0, parsed embedded code is kept and reused while its text does not change.
There is nothing to configure. The 64 most recently used pieces of embedded code are kept, up to 4 MiB of text in total.

## Troubleshooting

Start with `textbringer-tree-sitter doctor`. It lists the parsers and node maps that are installed.
In 3.2.0 and earlier it can stop with an error about `Pathname` on Ruby 3.x.
Run it as `RUBYOPT=-rpathname textbringer-tree-sitter doctor` there.

If a region stays plain:

1. Check that the embedded language's parser is listed, and install it with `textbringer-tree-sitter get <lang>`.
2. Restart Textbringer.
3. Check that `CONFIG[:tree_sitter_injection]` is not `false`.
4. Run with `TEXTBRINGER_TREE_SITTER_DEBUG=1` and look in `/tmp/tree_sitter_debug.log` for
   `injected parser unavailable: "<lang>"`. The name shown is the one the parser file must have.
