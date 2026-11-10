function pi --description 'Run Pi with automatic light/dark theme selection'
    # Subcommands must stay first on the command line, so the theme option is only added for sessions.
    switch "$argv[1]"
        case install remove uninstall update list config auth mcp
            command pi $argv
        case '*'
            command pi --use-theme light/dark $argv
    end
end
