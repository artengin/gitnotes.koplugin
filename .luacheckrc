std = "luajit"
max_line_length = 120
exclude_files = { ".lua/", ".luarocks/" }

files["spec/"] = {
    std = "+busted",
}
