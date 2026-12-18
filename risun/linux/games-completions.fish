# Loaded by risun/import.fish with the other Linux configuration files.
if status is-interactive; and command -q game-launcher
    game-launcher fish completions | source
end
