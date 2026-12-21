# Games launch commands (Linux only), backed by rgla and
# ~/.config/rgla/games.toml.
if command -q rgla
    rgla fish init | source
end
