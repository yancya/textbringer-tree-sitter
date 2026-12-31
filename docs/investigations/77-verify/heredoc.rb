q = <<~SQL
  SELECT name FROM users WHERE id = #{id}
SQL
s = <<~EOS
  plain text
EOS
