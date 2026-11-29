std = "luajit"
globals = { "G_reader_settings", "G_defaults" }
files["tests/"] = { globals = { "describe", "it", "before_each", "expect" } }
max_line_length = 110
