std = "luajit"
globals = { "G_reader_settings", "G_defaults" }
-- Methods keep `self` even when an implementation of an interface does not need it.
self = false
max_line_length = 110
-- Code of old releases, kept verbatim (see tests/legacy/README).
exclude_files = { "tests/legacy/*/**/*.lua" }
files["tests/"] = {
    globals = { "describe", "it", "before_each", "expect" },
    -- Test names and fixtures read better on one line.
    max_line_length = 130,
    unused_args = false,
}
