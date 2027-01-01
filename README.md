# textbringer-tree-sitter

Tree-sitter based syntax highlighting plugin for Textbringer.

## Features

- Accurate syntax parsing with Tree-sitter
- Properly highlights Terraform/HCL `for`, `in`, and function calls (which Rouge fails to recognize)
- Emacs-style feature-based level control
- Highlights SQL, HTML, JSON, etc. embedded in Ruby heredocs, and Ruby and HTML in ERB
- Customizable node mappings

## Installation

Version 3.x requires Ruby 3.3 or later and Textbringer 25 or later.

```ruby
gem 'textbringer-tree-sitter'
```

### Default Parsers

The following parsers are **automatically installed** during `gem install`:

- **ruby**
- **python**
- **javascript**
- **json**
- **bash**

These are downloaded from [Faveod/tree-sitter-parsers](https://github.com/Faveod/tree-sitter-parsers) and placed in `~/.textbringer/parsers/{platform}/`.

Faveod publishes prebuilt parsers for **macOS arm64** and **Linux x64** only.
On other platforms (Linux arm64, Intel Mac) `gem install` installs no parsers and tells you so.
Build them from source instead (needs `git` and a C compiler):

```bash
textbringer-tree-sitter get-all     # every Faveod parser
textbringer-tree-sitter get ruby    # or one at a time
```

The sources are the repositories and refs Faveod pins in the `parsers.toml` of the same release.

### Opt-out of Automatic Downloads

To skip automatic parser downloads (useful in offline or restricted environments), set the environment variable:

```bash
export TEXTBRINGER_TREE_SITTER_NO_DOWNLOAD=1
gem install textbringer-tree-sitter
```

When this variable is set:
- `gem install` will skip automatic parser downloads
- CLI commands (`get`, `get-all`) will refuse to download with an error message
- You can still manually place parsers in `~/.textbringer/parsers/{platform}/`

### Installing Additional Parsers

Use the CLI tool to install additional parsers:

```bash
# List available parsers and their installation status
textbringer-tree-sitter list

# Install a specific parser (downloads prebuilt or builds from source)
# Also generates a node_map if one doesn't exist in the gem
textbringer-tree-sitter get hcl
textbringer-tree-sitter get markdown

# Install parser only, skip node_map generation
textbringer-tree-sitter get markdown --no-map

# Install all Faveod prebuilt parsers at once
# (built from source on platforms without a prebuilt)
textbringer-tree-sitter get-all
```

### Parser Location

Parsers are stored in `~/.textbringer/parsers/{platform}/`.

```bash
# Diagnose installed parsers and node maps (--strict exits non-zero on problems)
textbringer-tree-sitter doctor

# Show parser directory
textbringer-tree-sitter path
```

## Usage

### Automatic Highlighting

Once a parser is installed and a node_map exists for the language, syntax highlighting is automatically enabled for the corresponding Mode (e.g., RubyMode, PythonMode, HCLMode).

The `get` command:
1. Downloads or builds the parser
2. Automatically generates a node_map if one doesn't exist in the gem
3. Places the node_map in `~/.textbringer/tree_sitter/node_maps/`

### Custom Modes

For custom Modes, call `use_tree_sitter`:

```ruby
class MyMode < ProgrammingMode
  extend Textbringer::TreeSitterAdapter::ClassMethods
  use_tree_sitter :ruby
end
```

See [Adding Lua](#worked-example-adding-lua) for a complete mode for a new language.

### Disabling Tree-sitter for Specific Modes

You can disable Tree-sitter highlighting for specific modes:

```ruby
# Disable for RubyMode (falls back to default Textbringer highlighting)
RubyMode.tree_sitter_enabled = false

# Re-enable when needed
RubyMode.tree_sitter_enabled = true
```

## Custom Languages

You can add languages not included in the gem by creating a configuration file.

### 1. Initialize config file

```bash
textbringer-tree-sitter init
```

This creates `~/.textbringer/tree_sitter/languages.yml`.

### 2. Edit the configuration file

```yaml
# Simple format (minimal config)
elixir:
  repo: elixir-lang/tree-sitter-elixir

# Detailed format (full control)
zig:
  repo: maxxnino/tree-sitter-zig
  branch: master
  commit: abc123  # Optional: pin to specific commit
  subdir: ""      # Optional: subdirectory within repo
  build_cmd: "cc -shared -fPIC -O2 -I{src}/src {src}/src/parser.c -o {output}"

# Use a fork instead of curated version
ruby:
  repo: my-username/tree-sitter-ruby
  branch: experimental

# Use Faveod prebuilt parser
groovy:
  source: faveod
```

### 3. Install the language

```bash
textbringer-tree-sitter get elixir
```

The custom language will override any curated language with the same name.

### 4. List all languages

```bash
textbringer-tree-sitter list
```

This shows both curated (built-in) and user-defined languages.

### Worked Example: Adding Lua

Lua is not in the curated list, so it shows the full flow, using
[tree-sitter-grammars/tree-sitter-lua](https://github.com/tree-sitter-grammars/tree-sitter-lua).

1. Create the config file with `textbringer-tree-sitter init`, then append this to
   `~/.textbringer/tree_sitter/languages.yml`:

   ```yaml
   lua:
     repo: tree-sitter-grammars/tree-sitter-lua
     branch: main
     commit: "99fc677e6971c425e8d407f59c77ab897e585c92"  # v0.2.0
   ```

   `commit` is optional, but pinning it keeps the build reproducible. `build_cmd` is only
   needed when auto-detection fails. It runs as a shell command, so only use configuration
   you trust.

2. Build the parser and generate a node map:

   ```bash
   textbringer-tree-sitter get lua
   ```

   The node map is written to `~/.textbringer/tree_sitter/node_maps/lua.rb`. Textbringer
   loads files in that directory automatically. Running `get lua` again keeps your edits,
   while `generate-map lua` overwrites them.

3. Edit the generated node map. The mapping is a heuristic guess, so it needs two fixes:

   - Some keywords end up in the "Unmapped nodes" comment (`local`, `then`, `elseif`,
     `repeat`, `break_statement`). Add them to `keyword`.
   - Remove nodes that have children, such as `variable_declaration` and `function_call`.
     Prefer leaf tokens: a mapped node that has children colors its whole span, and that
     color ends at the first child with a different face.

   The result looks like this (the node list depends on the grammar version):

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

4. Textbringer has no Lua mode, so define one in `~/.textbringer.rb`:

   ```ruby
   class LuaMode < ProgrammingMode
     self.file_name_pattern = /\.lua\z/
     extend Textbringer::TreeSitterAdapter::ClassMethods
     use_tree_sitter :lua

     # ProgrammingMode binds Enter and Tab to indent_line; without it they raise an error.
     def indent_line
     end
   end
   ```

Restart Textbringer and open a `.lua` file to see the result.

#### Troubleshooting

- **No colors**: run `textbringer-tree-sitter doctor`. It reports parsers that fail to load,
  grammars outside the supported ABI range, and missing node maps.
- **Unsupported `LANGUAGE_VERSION`**: pin a `commit:` whose `src/parser.c` is within the range
  printed by
  `ruby -rtree_sitter -e 'p TreeSitter::MIN_COMPATIBLE_LANGUAGE_VERSION, TreeSitter::LANGUAGE_VERSION'`.
- **`Error: Build failed`**: auto-detection expects `src/parser.c` and an optional
  `src/scanner.c` or `src/scanner.cc`. Other layouts need an explicit `build_cmd`.
- **Language not listed**: use a lowercase key, and check that the file is valid YAML with a
  `repo` for each GitHub language.

## Language Injection

Ruby heredocs are highlighted in the language named by their tag:

```ruby
query = <<~SQL
  SELECT * FROM #{table} WHERE id = 1
SQL
```

This works for any tag that matches a language name (`SQL`, `HTML`, `JSON`, ...), as long as
that language has a node map and its parser is installed (e.g. `textbringer-tree-sitter get sql`).
Other tags, such as `EOS`, keep the plain string color. Restart Textbringer after installing a parser.
Tags are matched without regard to case, and aliases such as `JS` work.

ERB files (`.erb`) are highlighted as Ruby inside the tags and HTML outside them. Install the
parsers with `textbringer-tree-sitter get embedded-template` and `textbringer-tree-sitter get html`.

To turn it off:

```ruby
CONFIG[:tree_sitter_injection] = false
```

To resolve tags yourself, register a rule for the same node type. It replaces the bundled one:

```ruby
Textbringer::TreeSitter::InjectionMaps.register(:ruby, [
  { node_type: :heredoc_body, content: :heredoc_content, language: :sql }
])
```

`language` is a Symbol or a Proc that receives the host node and the source text and returns a
Symbol or `nil`.

Injection is one level deep: a heredoc inside an ERB tag is not highlighted as SQL.

See [docs/language-injection.md](docs/language-injection.md) for the recognized tags, the rule
options, a recipe for mapping your own heredoc tags, and troubleshooting.

## Customization

### Highlight Level (Emacs-style)

```ruby
# ~/.textbringer.rb

# Level 1: comment, string only
# Level 2: + keyword, type, constant
# Level 3: + function_name, variable, number, property (default)
# Level 4: + operator, punctuation, builtin

CONFIG[:tree_sitter_highlight_level] = 4
```

### Individual Feature Selection

```ruby
CONFIG[:tree_sitter_enabled_features] = [:comment, :string, :keyword]
```

### Custom Node Mappings

```ruby
Textbringer::TreeSitter::NodeMaps.register(:ruby, {
  my_custom_node: :keyword
})
```

### Custom Parser Path

```ruby
CONFIG[:tree_sitter_parser_dir] = "/path/to/your/parsers"
```

## Supported Languages

### Ready to Use (Prebuilt + Node Map Included)

These parsers are available from Faveod and include node_maps in the gem:

| Language | Auto-installed on `gem install` | Command |
|----------|--------------------------------|---------|
| bash | ✅ | `textbringer-tree-sitter get bash` |
| c | | `textbringer-tree-sitter get c` |
| c-sharp | | `textbringer-tree-sitter get c-sharp` |
| cobol | | `textbringer-tree-sitter get cobol` |
| embedded-template | | `textbringer-tree-sitter get embedded-template` |
| groovy | | `textbringer-tree-sitter get groovy` |
| haml | | `textbringer-tree-sitter get haml` |
| html | | `textbringer-tree-sitter get html` |
| java | | `textbringer-tree-sitter get java` |
| javascript | ✅ | `textbringer-tree-sitter get javascript` |
| json | ✅ | `textbringer-tree-sitter get json` |
| pascal | | `textbringer-tree-sitter get pascal` |
| php | | `textbringer-tree-sitter get php` |
| python | ✅ | `textbringer-tree-sitter get python` |
| ruby | ✅ | `textbringer-tree-sitter get ruby` |
| rust | | `textbringer-tree-sitter get rust` |

### Build-required (Node Map Included)

These parsers require building from source but include node_maps:

| Language | Command | Repository |
|----------|---------|------------|
| HCL (Terraform) | `textbringer-tree-sitter get hcl` | mitchellh/tree-sitter-hcl |
| YAML | `textbringer-tree-sitter get yaml` | tree-sitter-grammars/tree-sitter-yaml |
| SQL | `textbringer-tree-sitter get sql` | m-novikov/tree-sitter-sql |

### Build-required (Node Map Not Included)

These parsers require building from source and node_map generation:

| Language | Command | Note |
|----------|---------|------|
| Go | `textbringer-tree-sitter get go` | Generates node_map in `~/.textbringer/tree_sitter/node_maps/` |
| TypeScript | `textbringer-tree-sitter get typescript` | Generates node_map in `~/.textbringer/tree_sitter/node_maps/` |
| TSX | `textbringer-tree-sitter get tsx` | Generates node_map in `~/.textbringer/tree_sitter/node_maps/` |
| Markdown | `textbringer-tree-sitter get markdown` | Generates node_map in `~/.textbringer/tree_sitter/node_maps/` |

To regenerate a node_map manually:
```bash
textbringer-tree-sitter generate-map <language>
```

## License

WTFPL - See [LICENSE](LICENSE) for details.

## Disclaimer

See [DISCLAIMER](DISCLAIMER) for details.
