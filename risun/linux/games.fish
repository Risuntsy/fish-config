# Games launch commands (Linux only), backed by game-launcher and
# ~/.config/game-launcher/games.toml.
if command -q game-launcher
    game-launcher fish init | source
end
