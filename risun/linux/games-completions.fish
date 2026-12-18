# Loaded by risun/import.fish with the other Linux configuration files.
for game in alice_in_cradle hypergryph_launcher hypergryph_launcher_daily naraka re1999 silver_palace
    set -l labwc_only " (labwc only)"
    set -l headless_only " (headless labwc only)"
    if contains -- $game hypergryph_launcher_daily
        set labwc_only ""
        set headless_only " (headless only)"
    else
        complete -c $game -l disable-gamemode -d "Disable GameMode"
        complete -c $game -l labwc -d "Run inside a nested labwc session"
    end

    complete -c $game -l wait -d "Run in the foreground instead of detaching"
    complete -c $game -l disable-wayland -d "Disable Proton Wayland"
    complete -c $game -l enable-mangohud -d "Enable MangoHud"
    complete -c $game -l proton -r -a 'dw ge' -d "Proton family (system first) or build directory"
    complete -c $game -l headless -d "Use the headless WLR backend and start wayVNC$labwc_only"
    complete -c $game -l disable-wayvnc -d "Disable wayVNC$headless_only"
end

for game in alice_in_cradle naraka
    complete -c $game -s k -l kill -d "Kill the game's wineserver"
end

complete -c aic --wraps alice_in_cradle

for game in aic alice_in_cradle naraka wineserver
    complete -c {$game}_kill -f
end

for game in aic alice_in_cradle naraka
    complete -c {$game}_kill -l proton -r -a 'dw ge' -d "Proton family (system first) or build directory"
end

# Hypergryph launchers accept one action at a time.
set -l hypergryph_action '__fish_seen_argument -l install -s k -l kill'
for launcher in hypergryph_launcher hypergryph_launcher_daily
    # No condition on --install: it would also hide the .exe paths after the flag.
    complete -c $launcher -l install -d "Download and run the Hypergryph installer (or a local .exe)" \
        -F -a '(__fish_complete_suffix .exe)'
    complete -c $launcher -n "not $hypergryph_action" -s k -l kill -d "Kill the launcher's wineserver"
    complete -c $launcher -l session-id -r -d "Register the nested labwc session by ID"
end

set -l re1999_action '__fish_seen_argument -l install -s k -l kill'
# No condition on --install: it would also hide the .exe paths after the flag.
complete -c re1999 -l install -d "Download and run the Reverse: 1999 installer (or a local .exe)" \
    -F -a '(__fish_complete_suffix .exe)'
complete -c re1999 -n "not $re1999_action" -s k -l kill -d "Kill the game's wineserver"

set -l silver_palace_action '__fish_seen_argument -l install -s k -l kill'
# No condition on --install: it would also hide the .exe paths after the flag.
complete -c silver_palace -l install -d "Download and run the Silver Palace installer (or a local .exe)" \
    -F -a '(__fish_complete_suffix .exe)'
complete -c silver_palace -n "not $silver_palace_action" -s k -l kill -d "Kill the launcher's wineserver"
complete -c silver_palace -l session-id -r -d "Register the nested labwc session by ID"

# wuwa_launcher / wuwa_launcher_daily: one action at a time; plain launch accepts the usual game flags.
set -l wuwa_launcher_action '__fish_seen_argument -l install -l patch -l restore -s k -l kill'
for launcher in wuwa_launcher wuwa_launcher_daily
    set -l labwc_only " (labwc only)"
    set -l headless_only " (headless labwc only)"
    if test "$launcher" = wuwa_launcher_daily
        set labwc_only ""
        set headless_only " (headless only)"
    end

    complete -c $launcher -f
    # No condition on --install: it would also hide the .exe paths after the flag.
    complete -c $launcher -l install -d "Download and run the Wuthering Waves installer (or a local .exe)" \
        -F -a '(__fish_complete_suffix .exe)'
    complete -c $launcher -n "not $wuwa_launcher_action" -l patch -d "Apply game link, WebView2 runtime, WPF, and launcher DLL fixes only"
    complete -c $launcher -n "not $wuwa_launcher_action" -l restore -d "Restore the unpatched launcher DLLs"
    complete -c $launcher -n "not $wuwa_launcher_action" -s k -l kill -d "Kill the launcher's wineserver"
    complete -c $launcher -l proton -r -a 'dw ge' -d "Proton family (system first) or build directory"
    complete -c $launcher -n '__fish_not_contain_opt -s k kill' -l launcher-dir -r -a '(__fish_complete_directories)' \
        -d "Launcher install directory"
    if test "$launcher" != wuwa_launcher_daily
        complete -c $launcher -n '__fish_not_contain_opt -s k patch restore kill' -l disable-gamemode -d "Disable GameMode"
        complete -c $launcher -n '__fish_not_contain_opt -s k patch restore kill' -l labwc -d "Run inside a nested labwc session"
    end
    complete -c $launcher -n '__fish_not_contain_opt -s k patch restore kill' -l enable-mangohud -d "Enable MangoHud"
    complete -c $launcher -n '__fish_not_contain_opt -s k patch restore kill' -l session-id -r -d "Register the nested labwc session by ID$labwc_only"
    complete -c $launcher -n '__fish_not_contain_opt -s k patch restore kill' -l headless -d "Use the headless WLR backend and start wayVNC$labwc_only"
    complete -c $launcher -n '__fish_not_contain_opt -s k patch restore kill' -l disable-wayvnc -d "Disable wayVNC$headless_only"
    complete -c $launcher -l wait -d "Run in the foreground instead of detaching"
end
set -l symphonic_rain_action '__fish_seen_argument -l setup -s k -l kill'
complete -c symphonic_rain -l setup -d "Initialize the Symphonic Rain Wine prefix (optional game directory)" \
    -a '(__fish_complete_directories)'
complete -c symphonic_rain -n "not $symphonic_rain_action" -s k -l kill -d "Kill the game's wineserver"
complete -c symphonic_rain -l proton -r -a 'dw ge' -d "Proton family (system first) or build directory"
complete -c symphonic_rain -l wait -d "Run in the foreground instead of detaching"
