# Games launch commands (Linux only)

source (path dirname (status filename))/game-proton.fish

set -g DW_PROTON_PATH (_game_resolve_proton dw 2>/dev/null)
set -g GE_PROTON_PATH (_game_resolve_proton ge 2>/dev/null)

set -g DEFAULT_GAME_PROTON dw


set -g _GAME_LABWC_SESSION (path resolve (path dirname (status filename))/labwc-daily-session.py)

# Launchers detach by default, like `code`: the command reruns itself with
# --wait in a new session, so closing the terminal does not take the game down.
# fish cannot background a function, hence the separate fish process. Output
# goes to a per-command log, replaced on each launch. _game_run accepts and
# drops --wait, so it never reaches the game executable.
function _game_detach --description "Rerun a game launcher with --wait, detached from the terminal"
    set -l name $argv[1]
    set -l state_home $XDG_STATE_HOME
    test -n "$state_home"; or set state_home $HOME/.local/state
    set -l log_dir $state_home/games
    mkdir -p $log_dir
    or return 1

    set -l log $log_dir/$name.log
    set -l lock $log_dir/$name.lock
    set -l cmd (string join -- ' ' (string escape -- $argv[1] --wait $argv[2..]))

    # Hold the lock across setsid --fork so the detached session owns it until exit;
    # redirect inside the child before execing fish so a rejected launch never truncates
    # the active log and stderr from fish command substitutions never leaks to the terminal.
    flock -n -E 75 "$lock" setsid --fork sh -c 'exec >"$1" 2>&1; exec fish --command "$2"' _ "$log" "$cmd" </dev/null
    set -l detach_status $status
    if test $detach_status -eq 75
        echo "$name: already running (lock: $lock)" >&2
        return 1
    end
    if test $detach_status -ne 0
        return $detach_status
    end
    echo "$name: started in background, log: $log"
end

# Proton builds that ship (or get updated in-place over) an older default_pfx
# template stamp the newer wine.inf mtime into .update-timestamp when creating a
# prefix, so wineboot skips wine.inf and leaves missing services (e.g. SamSs /
# lsass.exe for ACE) and stale Wine PE DLLs (e.g. older ntdll.dll mismatched
# against the newer unix ntdll.so, which causes immediate stack overflow /
# 0xDEADC0DE crashes in WuWa's Client-Win64-ShippingBase.dll). Reset
# .update-timestamp to 0 whenever SamSs is missing or prefix ntdll.dll differs
# from the active Proton build so wineboot refreshes the prefix cleanly.
function _game_refresh_stale_prefix --description "Refresh a prefix via wine.inf when SamSs is missing or Wine DLLs are stale"
    set -l proton $argv[1]
    set -l prefix $argv[2]
    set -l wine_inf "$proton/files/share/wine/wine.inf"
    test -f "$wine_inf"; or return 0

    set -l reason ""
    if test -f "$prefix/system.reg"
        and grep -q '^\[SamSsService\]' "$wine_inf"
        and not grep -qF 'Services\\\\SamSs]' "$prefix/system.reg"
        set reason "register SamSs"
    else
        set -l proton_ntdll64 "$proton/files/lib/wine/x86_64-windows/ntdll.dll"
        set -l prefix_ntdll64 "$prefix/drive_c/windows/system32/ntdll.dll"
        set -l proton_ntdll32 "$proton/files/lib/wine/i386-windows/ntdll.dll"
        set -l prefix_ntdll32 "$prefix/drive_c/windows/syswow64/ntdll.dll"
        if begin
                test -f "$proton_ntdll64"; and test -f "$prefix_ntdll64"
                and not cmp -s "$proton_ntdll64" "$prefix_ntdll64"
            end
            or begin
                test -f "$proton_ntdll32"; and test -f "$prefix_ntdll32"
                and not cmp -s "$proton_ntdll32" "$prefix_ntdll32"
            end
            set reason "refresh stale Wine DLLs"
        end
    end

    if test -n "$reason"
        echo "game_proton: resetting .update-timestamp in $prefix to $reason" >&2
        echo 0 >"$prefix/.update-timestamp"
    end
end

# Every launcher is a thin wrapper around _game_run. Each toggle has exactly one
# flag, the opposite of its default: Proton Wayland and gamemode are on unless
# disabled, while mangohud and labwc are off unless enabled. labwc is headed
# unless --headless; headless wayvnc is on unless --disable-wayvnc. Anything
# _game_run does not recognize is forwarded to the game executable.
function _game_run --description "Launch a Proton game via umu-run, directly or inside a labwc session"
    argparse --ignore-unknown \
        'name=' \
        'exe=' \
        'prefix=' \
        'proton=' \
        'gameid=' \
        'cwd=' \
        'env=+' \
        'disable-wayland' \
        'disable-gamemode' \
        'enable-mangohud' \
        'labwc' \
        'session-id=' \
        'headless' \
        'disable-wayvnc' \
        'retry-times=' \
        'wait' \
        -- $argv
    or return 1

    set -l game_args $argv

    set -l proton $DEFAULT_GAME_PROTON
    test -n "$_flag_proton"; and set proton $_flag_proton

    set -l name (basename $_flag_prefix)
    test -n "$_flag_name"; and set name $_flag_name

    set -l wayland 1
    set -q _flag_disable_wayland; and set wayland 0

    # A session ID names the nested compositor, so it only means something when
    # there is one. Without an ID the session simply goes unregistered.
    if test -n "$_flag_session_id"; and not set -q _flag_labwc
        echo "$name: --session-id requires --labwc" >&2
        return 1
    end
    if set -q _flag_headless; and not set -q _flag_labwc
        echo "$name: --headless requires --labwc" >&2
        return 1
    end
    if set -q _flag_disable_wayvnc; and not set -q _flag_labwc
        echo "$name: --disable-wayvnc requires --labwc" >&2
        return 1
    end

    set proton (_game_resolve_proton "$proton")
    or return 1

    if not test -f $_flag_exe
        echo "$name: game executable not found at: $_flag_exe" >&2
        return 1
    end

    if test -n "$_flag_cwd"; and not test -d $_flag_cwd
        echo "$name: game directory not found at: $_flag_cwd" >&2
        return 1
    end

    set -l env_vars \
        WINEPREFIX=$_flag_prefix \
        PROTONPATH=$proton \
        PROTON_ENABLE_WAYLAND=$wayland \
        MESA_VK_IGNORE_CONFORMANCE_WARNING=true
    test -n "$_flag_gameid"; and set -a env_vars GAMEID=$_flag_gameid
    # --env may be repeated; each value is a bare NAME=VALUE pair.
    set -q _flag_env; and set -a env_vars $_flag_env

    set -l command \
        umu-run \
        $_flag_exe \
        $game_args
    set -q _flag_enable_mangohud; and set command mangohud $command

    # gamemode is on by default, but labwc mode already runs the game inside a
    # dedicated session, so leave the host governor alone there.
    if not set -q _flag_disable_gamemode; and not set -q _flag_labwc
        set command gamemoderun $command
    end

    mkdir -p $_flag_prefix
    _game_refresh_stale_prefix "$proton" "$_flag_prefix"

    # Some games only run from their own directory. env changes directory for
    # the game alone, so the launcher never leaves the shell somewhere else.
    set -l env_cmd env
    test -n "$_flag_cwd"; and set env_cmd env --chdir=$_flag_cwd

    # Retrying is off by default: a game that dies should surface the error
    # rather than silently relaunch. Callers whose game has a known flaky
    # startup (e.g. an anti-cheat driver race) opt in with --retry-times.
    # Only a fast failure is retried; a crash minutes into a session is a real
    # problem and should be reported instead of retried away.
    set -l max_attempts 1
    test -n "$_flag_retry_times"; and set max_attempts $_flag_retry_times
    set -l fail_seconds 60

    if not set -q _flag_labwc
        for attempt in (seq $max_attempts)
            set -l started (date +%s)
            systemd-inhibit \
                --what=idle \
                --who=$name \
                --why="Game is running" \
                $env_cmd \
                $env_vars \
                $command
            set -l game_status $status
            set -l elapsed (math (date +%s) - $started)

            if test $game_status -eq 0
                return 0
            end
            if test $attempt -eq $max_attempts; or test $elapsed -ge $fail_seconds
                return $game_status
            end
            echo "$name: exited $game_status after $elapsed""s, attempt $attempt/$max_attempts" >&2
        end
        return 1
    end

    # Keep the pad on the host session instead of the nested game. An empty
    # allowlist ignores every controller, so this does not break when the pad
    # is switched to a mode that reports a different VID/PID -- and unlike
    # SDL_GAMECONTROLLER_IGNORE_DEVICES, Proton does not drop it when its own
    # Wayland backend is on.
    set -a env_vars SDL_GAMECONTROLLER_IGNORE_DEVICES_EXCEPT=0x0000/0x0000

    set -l session_argv uv run python $_GAME_LABWC_SESSION run
    test -n "$_flag_session_id"; and set -a session_argv --session-id "$_flag_session_id"
    # Headed labwc already has a window on the host, so skip wayVNC. Headless
    # has no local screen, so start wayVNC unless the caller opts out.
    set -l backend wayland
    if set -q _flag_headless
        set backend headless
        set -q _flag_disable_wayvnc; and set -a session_argv --disable-wayvnc
    else
        set -a session_argv --auto-output --disable-wayvnc
    end

    for attempt in (seq $max_attempts)
        set -l status_file (mktemp)
        or return 1
        set -l session_command (string join -- ' ' (string escape -- \
            $session_argv --exit-status-file $status_file \
            $env_cmd \
            $env_vars \
            $command))
        set -l started (date +%s)
        # Daily sessions must not publish their display to the systemd/D-Bus
        # activation environment: services would then open windows inside them.
        env WLR_BACKENDS=$backend LABWC_UPDATE_ACTIVATION_ENV=0 \
            labwc \
            --session "$session_command"
        set -l game_status $status
        if test $game_status -eq 0
            # A missing result means the session helper did not finish.
            set game_status 1
            set -l session_status (string trim -- (cat $status_file))
            if string match -qr '^[0-9]+$' -- "$session_status"
                set game_status $session_status
            end
        end
        command unlink $status_file
        set -l elapsed (math (date +%s) - $started)

        if test $game_status -eq 0
            return 0
        end
        if test $attempt -eq $max_attempts; or test $elapsed -ge $fail_seconds
            return $game_status
        end
        echo "$name: exited $game_status after $elapsed""s, attempt $attempt/$max_attempts" >&2
    end
    return 1
end

# Prints {"wayland_display": ..., "vnc_port": ...} for a session that is up,
# so another terminal can reach the nested compositor a daily launcher created.
function game_session --description "Print a labwc daily session's connection details as JSON"
    # The Python CLI needs `get <id>`. Accept both `game_session wuwa` and
    # `game_session get wuwa` so a leading get is not passed through twice.
    set -l id $argv
    if test (count $id) -ge 1; and test $id[1] = get
        set -e id[1]
    end
    uv run python $_GAME_LABWC_SESSION get $id
end

function wineserver_kill --description "Kill the wineserver for the current PROTONPATH/WINEPREFIX"
    if test -z "$PROTONPATH"
        echo "wineserver_kill: PROTONPATH is not set" >&2
        return 1
    end

    if test -z "$WINEPREFIX"
        echo "wineserver_kill: WINEPREFIX is not set" >&2
        return 1
    end

    set -l wineserver "$PROTONPATH/files/bin/wineserver"

    if not test -x $wineserver
        echo "wineserver_kill: wineserver not found at: $wineserver" >&2
        return 1
    end

    env WINEPREFIX="$WINEPREFIX" $wineserver -k
end

function _game_normalize_flags --description "Normalize -k, --install <exe>, and --setup <dir> before -- without splitting single-dash game flags"
    set -l seen_sep 0
    set -l i 1
    set -l n (count $argv)
    while test $i -le $n
        set -l arg $argv[$i]
        if test $seen_sep -eq 0
            if test "$arg" = --
                set seen_sep 1
                printf '%s\0' --
                set i (math $i + 1)
                continue
            else if test "$arg" = -k
                printf '%s\0' --kill
                set i (math $i + 1)
                continue
            else if test "$arg" = --install; and test $i -lt $n
                set -l next $argv[(math $i + 1)]
                if test -n "$next"; and test "$next" != --; and not string match -q -- '-*' "$next"
                    if string match -qir '\.exe$' -- "$next"; or test -f "$next"
                        printf '%s\0' "--install=$next"
                        set i (math $i + 2)
                        continue
                    end
                end
            else if test "$arg" = --setup; and test $i -lt $n
                set -l next $argv[(math $i + 1)]
                if test -n "$next"; and test "$next" != --; and not string match -q -- '-*' "$next"
                    printf '%s\0' "--setup=$next"
                    set i (math $i + 2)
                    continue
                end
            end
        end
        printf '%s\0' "$arg"
        set i (math $i + 1)
    end
end

function _game_kill_trees --description "Terminate detached launcher process trees cleanly"
    set -l initial
    for pid in $argv
        if test -n "$pid"; and test "$pid" != "$fish_pid"; and not contains -- "$pid" $initial
            set -a initial $pid
        end
    end
    test (count $initial) -gt 0; or return 1

    # Walk descendants of every candidate PID. fuser returns both the wrapper
    # fish process and any children that inherited the lock fd, so prune child
    # PIDs out of $roots to ensure descendants are stopped before their wrapper
    # (allowing _wuwa_with_saved to restore state and release locks cleanly).
    set -l queue $initial
    set -l seen $initial
    set -l descendants
    while test (count $queue) -gt 0
        set -l pid $queue[1]
        set -e queue[1]
        for child in (pgrep -P "$pid" 2>/dev/null)
            if test "$child" = "$fish_pid"
                continue
            end
            contains -- "$child" $descendants; or set -a descendants $child
            if not contains -- "$child" $seen
                set -a seen $child
                set -a queue $child
            end
        end
    end

    set -l roots
    for pid in $initial
        if not contains -- "$pid" $descendants
            set -a roots $pid
        end
    end

    if test (count $descendants) -gt 0
        set -l rev_desc
        for idx in (seq (count $descendants) -1 1)
            set -a rev_desc $descendants[$idx]
        end
        kill -TERM $rev_desc 2>/dev/null
        for tick in (seq 15)
            set -l alive 0
            for pid in $rev_desc
                if kill -0 "$pid" 2>/dev/null
                    set alive 1
                    break
                end
            end
            test $alive -eq 0; and break
            sleep 0.1
        end
        set -l stubborn_desc
        for pid in $rev_desc
            if kill -0 "$pid" 2>/dev/null
                set -a stubborn_desc $pid
            end
        end
        if test (count $stubborn_desc) -gt 0
            kill -KILL $stubborn_desc 2>/dev/null
        end

        # Allow root fish wrappers to finish cleanup traps / restore calls.
        for tick in (seq 10)
            set -l alive 0
            for pid in $roots
                if kill -0 "$pid" 2>/dev/null
                    set alive 1
                    break
                end
            end
            test $alive -eq 0; and break
            sleep 0.1
        end
    end

    set -l remaining_roots
    for pid in $roots
        if kill -0 "$pid" 2>/dev/null
            set -a remaining_roots $pid
        end
    end
    if test (count $remaining_roots) -gt 0
        kill -TERM $remaining_roots 2>/dev/null
        for tick in (seq 10)
            set -l alive 0
            for pid in $remaining_roots
                if kill -0 "$pid" 2>/dev/null
                    set alive 1
                    break
                end
            end
            test $alive -eq 0; and break
            sleep 0.1
        end
        set -l stubborn_roots
        for pid in $remaining_roots
            if kill -0 "$pid" 2>/dev/null
                set -a stubborn_roots $pid
            end
        end
        if test (count $stubborn_roots) -gt 0
            kill -KILL $stubborn_roots 2>/dev/null
        end
    end
    return 0
end

function _game_kill --description "Kill the wineserver (and any lingering detached processes) for a game prefix and clean up unlocked lock files"
    argparse 'prefix=' 'proton=' 'name=' -- $argv
    or return 1

    set -l proton $DEFAULT_GAME_PROTON
    test -n "$_flag_proton"; and set proton $_flag_proton
    set proton (_game_resolve_proton "$proton")
    or return 1

    set -lx PROTONPATH $proton
    set -lx WINEPREFIX $_flag_prefix
    wineserver_kill
    set -l kill_status $status

    # If the prefix was started with another Proton build, or the prefix / lock
    # file was removed while running, wineserver -k cannot reach it; fall back
    # to stopping any lock holders or detached `fish --command <name> --wait`
    # process trees, and remove the lock file once no process holds it.
    if test -n "$_flag_name"
        set -l state_home $XDG_STATE_HOME
        test -n "$state_home"; or set state_home $HOME/.local/state
        set -l lock "$state_home/games/$_flag_name.lock"
        set -l escaped_name (string escape --style=regex -- "$_flag_name")
        set -l wait_pattern "^fish (--command|-lc) $escaped_name (.* )?--wait(\$| )"

        if test $kill_status -eq 0
            for tick in (seq 20)
                set -l still_running 0
                if test -f "$lock"; and not flock -n "$lock" true 2>/dev/null
                    set still_running 1
                else if pgrep -f -- "$wait_pattern" >/dev/null 2>&1
                    set still_running 1
                end
                test $still_running -eq 0; and break
                sleep 0.1
            end
        end

        set -l roots
        if test -f "$lock"; and not flock -n "$lock" true 2>/dev/null
            for pid in (fuser "$lock" 2>/dev/null | string match -ra '[0-9]+')
                contains -- "$pid" $roots; or set -a roots $pid
            end
            if command -q lslocks
                set -l lock_real (path resolve -- "$lock")
                for pid in (lslocks --noheadings --raw --notruncate --output PID,PATH 2>/dev/null | awk -v p="$lock_real" '{pid=$1; sub(/^[^ ]+ /, ""); if ($0 == p) print pid}')
                    contains -- "$pid" $roots; or set -a roots $pid
                end
            end
        end
        for pid in (pgrep -f -- "$wait_pattern" 2>/dev/null)
            contains -- "$pid" $roots; or set -a roots $pid
        end
        if test (count $roots) -gt 0
            _game_kill_trees $roots
            and set kill_status 0
            for tick in (seq 10)
                if not test -f "$lock"; or flock -n "$lock" true 2>/dev/null
                    break
                end
                sleep 0.1
            end
        end

        # Release/remove any unlocked lock file (including when nothing was
        # running before --kill). flock -n ensures an active lock held by a
        # live process is never unlinked.
        if test -f "$lock"
            if flock -n "$lock" rm -f "$lock" 2>/dev/null
                set kill_status 0
            end
        end
    end

    return $kill_status
end

function _game_win_path_to_unix --description "Resolve a Windows path from Wine registry into a host path inside WINEPREFIX"
    set -l prefix $argv[1]
    set -l win_path $argv[2]
    set -l norm (string replace -a '\\\\' '/' -- "$win_path")
    set norm (string replace -a '\\' '/' -- "$norm")
    set norm (string trim -r -c '/' -- "$norm")
    if set -l parts (string match -r '^([A-Za-z]):/(.*)$' -- "$norm")
        set -l drive (string lower -- "$parts[2]")
        path resolve -- "$prefix/dosdevices/$drive:/$parts[3]"
        return 0
    end
    return 1
end

function _game_link_dir --description "Symlink a shared game directory into a Wine prefix, healing missing/broken links and empty placeholders"
    argparse 'name=' 'src=' 'dest=' -- $argv
    or return 1

    set -l name $_flag_name
    set -l src $_flag_src
    set -l dest $_flag_dest

    set -l src_real (path resolve -- "$src")
    set -l parent (path dirname -- "$dest")
    mkdir -p "$parent"
    or return 1

    if test -L "$dest"
        if test (path resolve -- "$dest") = "$src_real"
            return 0
        end
    else if test -e "$dest"
        # Replace an empty placeholder directory created by a launcher,
        # but never clobber a non-empty real directory.
        if test -d "$dest"; and test -z (find "$dest" -mindepth 1 -maxdepth 1 -print -quit 2>/dev/null)
            rmdir "$dest"
            or return 1
        else
            echo "$name: skipping non-symlink game path: $dest" >&2
            return 0
        end
    end

    ln -sfrT -- "$src" "$dest"
    or begin
        echo "$name: failed to link $dest -> $src" >&2
        return 1
    end
    echo "$name: linked $dest -> $src" >&2
end

function _game_download_installer --description "Download an official game archive or installer with flock and optional version cache"
    argparse 'name=' 'url=' 'dest=' 'label=' 'version=' -- $argv
    or return 1

    set -l name $_flag_name
    set -l url $_flag_url
    set -l dest $_flag_dest
    set -l label "official installer"
    test -n "$_flag_label"; and set label $_flag_label
    set -l cache_version $_flag_version

    if test -n "$cache_version"; and test -s "$dest"; and test -f "$dest.version"
        if test (string trim -- (cat "$dest.version")) = "$cache_version"
            echo "$name: using cached $label ($cache_version): $dest" >&2
            return 0
        end
    end

    set -l cache_dir (path dirname -- "$dest")
    mkdir -p "$cache_dir"
    or return 1

    set -l tmp "$dest.part"
    set -l lock "$dest.lock"

    set -l dl_cmd
    if command -q aria2c
        set dl_cmd aria2c --allow-overwrite=true --auto-file-renaming=false \
            --continue=false --console-log-level=warn --summary-interval=0 \
            --download-result=hide -x 8 -s 8 -k 1M \
            -d "$cache_dir" -o (path basename -- "$tmp") "$url"
    else
        set dl_cmd curl -fL --progress-bar -o "$tmp" "$url"
    end

    echo "$name: downloading $label to: $dest" >&2
    # Run directly in the foreground (not inside command substitution) so Ctrl-C
    # reaches the downloader immediately; flock prevents concurrent downloads.
    flock -n -E 75 "$lock" $dl_cmd
    set -l dl_status $status
    if test $dl_status -eq 75
        echo "$name: another download is already in progress" >&2
        return 75
    end
    if test $dl_status -ne 0
        rm -f "$tmp" "$tmp.aria2"
        echo "$name: failed to download $label" >&2
        return $dl_status
    end

    mv -f "$tmp" "$dest"
    or return 1
    test -n "$cache_version"; and printf '%s\n' "$cache_version" >"$dest.version"
    return 0
end

function _game_download_redirect --description "Resolve a redirect download URL for versioned caching, then download with _game_download_installer"
    argparse 'name=' 'url=' 'dest=' 'label=' -- $argv
    or return 1

    set -l name $_flag_name
    set -l endpoint $_flag_url
    set -l dest $_flag_dest
    set -l label_args
    test -n "$_flag_label"; and set label_args --label "$_flag_label"

    set -l dl_url "$endpoint"
    set -l version_args
    set -l headers (curl -sS -D - -o /dev/null --max-time 8 "$endpoint" 2>/dev/null)
    if test $status -eq 0
        for line in $headers
            set -l clean_line (string trim -- "$line")
            if set -l m (string match -ri '^location:\s*(\S+)$' -- "$clean_line")
                if string match -qr '^https?://' -- "$m[2]"
                    set dl_url "$m[2]"
                    set -l base_url (string replace -r '\?.*$' '' -- "$dl_url")
                    set -l ver (path basename -- "$base_url")
                    if test -n "$ver"
                        set version_args --version "$ver"
                    end
                    break
                end
            end
        end
    end

    _game_download_installer --name "$name" --url "$dl_url" --dest "$dest" $label_args $version_args
    set -l dl_status $status
    if test $dl_status -ne 0; and test $dl_status -ne 75; and test "$dl_url" != "$endpoint"
        _game_download_installer --name "$name" --url "$endpoint" --dest "$dest" $label_args $version_args
        return $status
    end
    return $dl_status
end

# --- Wuthering Waves ---------------------------------------------------------

function _wuwa_symlink_saved --description "Symlink WuWa Config, DeviceSaved, and LocalStorage"
    argparse 'saved-dir=' 'config-base=' -- $argv
    or return 1

    set -l saved_dir $_flag_saved_dir
    set -l config_base $_flag_config_base

    # The game recreates Saved/ from scratch after an update, so it may not
    # exist yet on the first launch afterwards.
    mkdir -p "$saved_dir"
    mkdir -p "$config_base/Config" "$config_base/DeviceSaved" "$config_base/LocalStorage"

    for name in Config DeviceSaved LocalStorage
        set -l target "$saved_dir/$name"
        set -l source "$config_base/$name"

        if test -L "$target"
            rm -f "$target"
        else if test -d "$target"
            if test -d "$target.bak"
                rm -rf "$target.bak"
            end
            mv "$target" "$target.bak"
        end

        # Launching with the link missing would write saves into the game
        # directory instead of the config base, so bail out loudly.
        if not ln -s "$source" "$target"
            echo "wuwa_launcher: failed to link $target -> $source" >&2
            return 1
        end
    end
end

function _wuwa_restore_saved --description "Restore WuWa Config, DeviceSaved, and LocalStorage"
    argparse 'saved-dir=' -- $argv
    or return 1

    set -l saved_dir $_flag_saved_dir

    for name in Config DeviceSaved LocalStorage
        set -l target "$saved_dir/$name"
        if test -L "$target"
            rm -f "$target"
        end
        if test -d "$target.bak"
            mv "$target.bak" "$target"
        end
    end
end

# Redirect the shared save directories exclusively until the command exits.
function _wuwa_cleanup_stale_saved --description "Restore WuWa Saved symlinks left behind by a dead launcher when the save lock is free"
    argparse 'saved-dir=' 'config-base=' -- $argv
    or return 1

    set -l saved_dir $_flag_saved_dir
    set -l config_base (path resolve -- "$_flag_config_base")
    set -l lock_file (path dirname -- "$saved_dir")/.wuwa-saved.lock
    test -f "$lock_file"; or return 0

    begin
        flock --nonblock 9; or return 0
        set -l owned 0
        for sub in Config DeviceSaved LocalStorage
            set -l target "$saved_dir/$sub"
            if test -L "$target"; and test (path resolve -- "$target") = "$config_base/$sub"
                set owned 1
                break
            end
        end
        if test $owned -eq 1
            _wuwa_restore_saved --saved-dir "$saved_dir"
        end
    end 9>"$lock_file"
end

function _wuwa_with_saved --description "Hold the shared WuWa save-directory lock while running a command"
    argparse 'saved-dir=' 'config-base=' -- $argv
    or return 1

    set -l saved_dir $_flag_saved_dir
    set -l lock_dir (path dirname "$saved_dir")
    mkdir -p "$lock_dir"
    or return 1

    # Keep the lock file in Client: Saved can be recreated by game updates.
    # The open descriptor holds the lock through both launch and restoration.
    begin
        if not flock --nonblock 9
            echo "wuwa_launcher: shared save directory is in use: $saved_dir" >&2
            return 1
        end

        _wuwa_symlink_saved --saved-dir "$saved_dir" --config-base "$_flag_config_base"
        or return 1

        $argv
        set -l game_status $status
        _wuwa_restore_saved --saved-dir "$saved_dir"
        return $game_status
    end 9>"$lock_dir/.wuwa-saved.lock"
end

# Run the official Wuthering Waves launcher under Proton (desktop and daily
# labwc prefixes are kept separate, sharing $HOME/Games/.bin/wuwa via symlinks
# and swapping Client/Saved through _wuwa_with_saved).
# Run --install once (downloads the official installer, caches WebView2, and
# applies all links/registry/WebView2/DLL fixes on exit), then launch normally.
#
# Out of the box the launcher window fails under Wine:
# 1. KuroGames Launcher 3.2+ does not bundle KRWebViewRuntime; without it,
#    MainWindow closes after ~64ms and hands off to a broken in-Wine WebView2
#    downloader.
# 2. WPF crashes in DXVK D3D9 (CreateOffscreenPlainSurface self-copying a
#    read-only user memory pointer) and transparent WPF windows never render.
# The workarounds are to unpack Kuro's official KRWebViewRuntime into the
# active version directory, report Windows 7 to WebView2, force WPF software
# rendering via Avalon.Graphics, and binary-patch AllowsTransparency in
# launcher_main.dll and launcher_updater.dll
# (github.com/timetetng/wutheringwaves-cli-manager docs/wuwa-launcher.md).
# All fixes and game symlinks are self-healed on every launch so launcher or
# game updates cannot leave the prefix broken.
# The launcher keeps each release in a version directory; use the newest.
function _wuwa_launcher_dir --description "Resolve the Wuthering Waves / KuroGames launcher directory in a WINEPREFIX"
    set -l prefix $argv[1]
    if test -f "$prefix/system.reg"
        set -l reg_paths (awk '
            /^\[/ {
                lc = tolower($0)
                in_sec = (lc ~ /krinstall kurogames launcher\]/ || lc ~ /krinstall wuthering waves\]/)
                next
            }
            in_sec && /^"(LauncherPath|InstallPath|InstallLocation)"=".*"$/ {
                sub(/^"[^"]+"="/, "")
                sub(/"$/, "")
                if ($0 != "") print
            }
        ' "$prefix/system.reg")
        for win_path in $reg_paths
            if set -l resolved (_game_win_path_to_unix "$prefix" "$win_path")
                if test -f "$resolved/launcher.exe"
                    echo "$resolved"
                    return 0
                end
            end
        end
    end

    for candidate in \
        "$prefix/drive_c/Program Files/KuroGames Launcher" \
        "$prefix/drive_c/Program Files/Wuthering Waves" \
        "$prefix/drive_c/KuroGames Launcher" \
        "$prefix/drive_c/Wuthering Waves"
        if test -f "$candidate/launcher.exe"
            echo "$candidate"
            return 0
        end
    end

    echo "$prefix/drive_c/Program Files/KuroGames Launcher"
end

function _wuwa_launcher_version_dir --description "Print the newest Kuro launcher version directory containing launcher_main.dll"
    set -l launcher_dir $argv[1]
    set -l name wuwa_launcher
    test (count $argv) -ge 2; and set name $argv[2]

    set -l version_dir (path filter -d "$launcher_dir"/*.*.*.* | sort -V | tail -n1)
    if test -z "$version_dir"
        echo "$name: no version directory in: $launcher_dir" >&2
        return 1
    end
    set -l dll "$version_dir/launcher_main.dll"
    if not test -f "$dll"
        echo "$name: launcher_main.dll not found at: $dll" >&2
        return 1
    end
    echo "$version_dir"
end

function _wuwa_launcher_dll --description "Print the newest launcher_main.dll path"
    set -l version_dir (_wuwa_launcher_version_dir $argv)
    or return 1
    echo "$version_dir/launcher_main.dll"
end

function _wuwa_link_game --description "Symlink the shared Wuthering Waves install into a launcher prefix"
    argparse 'name=' 'prefix=' 'launcher-dir=' 'allow-missing' -- $argv
    or return 1

    set -l name wuwa_launcher
    test -n "$_flag_name"; and set name $_flag_name
    set -l prefix $_flag_prefix
    set -l launcher_dir $_flag_launcher_dir
    set -l game_src "$HOME/Games/.bin/wuwa"

    if not test -d "$game_src/Client"
        if set -q _flag_allow_missing
            echo "$name: shared game data not found at $game_src/Client, skipping link" >&2
            return 0
        end
        echo "$name: game data not found at: $game_src/Client" >&2
        return 1
    end

    set -l targets "$launcher_dir/Wuthering Waves Game"
    set -l legacy_target "$prefix/drive_c/Program Files/Wuthering Waves/Wuthering Waves Game"
    if test (path normalize -- "$legacy_target") != (path normalize -- "$targets[1]")
        set -a targets "$legacy_target"
    end

    for dest in $targets
        _game_link_dir --name "$name" --src "$game_src" --dest "$dest"
        or return 1
    end

    # Keep KRWebClient's bitmap fallback enabled so in-game webviews render
    # even after game updates recreate KRSDKWebViewOSR.
    set -l webclient "$game_src/Client/Binaries/Win64/ThirdParty/KrPcSdk_Mainland/KRSDKRes/KRSDKWebViewOSR/KRWebClient.exe"
    set -l flag_file (path dirname -- "$webclient")/usebitmap.flag
    if test -f "$webclient"; and not test -f "$flag_file"
        touch "$flag_file"
    end
end

function _wuwa_webview_download --description "Download Kuro's official KRWebViewRuntime.zip archive"
    set -l dest $argv[1]
    set -l name wuwa_launcher
    test (count $argv) -ge 2; and set name $argv[2]

    set -l meta_url "https://prod-cn-alicdn-gamestarter.kurogame.com/launcher/launcher/10003_Y8xXrXk65DqFHEDgApn3cpK5lfczpFx5/G152/index.json"
    set -l expected_md5 ""
    set -l runtime_version ""
    set -l urls

    set -l json (curl -fsSL --compressed "$meta_url" 2>/dev/null)
    if test $status -eq 0; and test -n "$json"
        if command -q jq
            set runtime_version (printf '%s' "$json" | jq -r '.experiment.componentList[]? | select(.Id == "KRWebViewRuntime") | .version // empty' | head -n1)
            set expected_md5 (printf '%s' "$json" | jq -r '.experiment.componentList[]? | select(.Id == "KRWebViewRuntime") | .md5 // empty' | head -n1)
            set -l rel_path (printf '%s' "$json" | jq -r '.experiment.componentList[]? | select(.Id == "KRWebViewRuntime") | .path // empty' | head -n1)
            if test -n "$rel_path"
                for cdn in (printf '%s' "$json" | jq -r '.default.cdnList[]?.url // empty | select(startswith("http"))')
                    set -l base (string trim -r -c '/' -- "$cdn")
                    set -l rel (string trim -l -c '/' -- "$rel_path")
                    set -a urls "$base/$rel"
                end
            end
        else
            set -l parsed (printf '%s' "$json" | uv run --no-project python -c '
import json, sys
data = json.load(sys.stdin)
comps = data.get("experiment", {}).get("componentList") or []
comp = next((c for c in comps if c.get("Id") == "KRWebViewRuntime"), None) or {}
print(comp.get("version") or "")
print(comp.get("md5") or "")
rel = (comp.get("path") or "").lstrip("/")
if rel:
    for item in data.get("default", {}).get("cdnList") or []:
        url = item.get("url")
        if isinstance(url, str) and url.startswith(("https://", "http://")):
            print(url.rstrip("/") + "/" + rel)
')
            if test $status -eq 0; and test (count $parsed) -ge 2
                set runtime_version $parsed[1]
                set expected_md5 $parsed[2]
                if test (count $parsed) -ge 3
                    set urls $parsed[3..]
                end
            end
        end
    end

    if test (count $urls) -eq 0
        set urls \
            "https://pcdownload-aliyun.aki-game.com/launcher/environment/KRWebViewRuntime.zip" \
            "https://pcdownload-huoshan.aki-game.com/launcher/environment/KRWebViewRuntime.zip" \
            "https://pcdownload-qcloud.aki-game.com/launcher/environment/KRWebViewRuntime.zip"
    end

    test -n "$runtime_version"; and echo "$name: official KRWebViewRuntime version: $runtime_version" >&2

    for url in $urls
        _game_download_installer --name "$name" --label "WebView2 runtime" --url "$url" --dest "$dest"
        set -l dl_status $status
        if test $dl_status -eq 75
            return 1
        end
        if test $dl_status -ne 0
            continue
        end
        if test -n "$expected_md5"
            set -l actual_md5 (md5sum "$dest" | string split ' ')[1]
            if test (string lower -- "$actual_md5") != (string lower -- "$expected_md5")
                echo "$name: KRWebViewRuntime.zip checksum mismatch (expected $expected_md5, got $actual_md5)" >&2
                rm -f "$dest"
                continue
            end
        end
        return 0
    end
    return 1
end

function _wuwa_ensure_webview --description "Ensure KRWebViewRuntime is unpacked in the active launcher version directory"
    set -l version_dir $argv[1]
    set -l name wuwa_launcher
    test (count $argv) -ge 2; and set name $argv[2]

    set -l runtime_dir "$version_dir/KRWebViewRuntime"
    if test -f "$runtime_dir/msedgewebview2.exe"; and test -f "$runtime_dir/msedge.dll"
        return 0
    end

    set -l cache_home $XDG_CACHE_HOME
    test -n "$cache_home"; or set cache_home $HOME/.cache
    set -l zip "$cache_home/games/KRWebViewRuntime.zip"

    if not test -s "$zip"
        _wuwa_webview_download "$zip" "$name"
        or return 1
    end

    set -l tmp_dir "$version_dir/.KRWebViewRuntime.tmp"
    for attempt in 1 2
        rm -rf "$tmp_dir"
        mkdir -p "$tmp_dir"
        or return 1

        if unzip -q -o "$zip" -d "$tmp_dir"
            and test -f "$tmp_dir/msedgewebview2.exe"
            and test -f "$tmp_dir/msedge.dll"
            rm -rf "$runtime_dir"
            mv "$tmp_dir" "$runtime_dir"
            or return 1
            echo "$name: installed KRWebViewRuntime into $runtime_dir" >&2
            return 0
        end

        rm -rf "$tmp_dir"
        if test $attempt -eq 1
            echo "$name: cached KRWebViewRuntime.zip failed extraction, re-downloading" >&2
            rm -f "$zip"
            _wuwa_webview_download "$zip" "$name"
            or return 1
        end
    end

    echo "$name: failed to unpack KRWebViewRuntime into $runtime_dir" >&2
    return 1
end

function _wuwa_patch_dll --description "Patch AllowsTransparency in a Kuro launcher WPF DLL"
    set -l dll $argv[1]
    set -l name wuwa_launcher
    test (count $argv) -ge 2; and set name $argv[2]

    test -f "$dll"; or return 0
    if not grep -qa (printf '\x12AllowsTransparency') "$dll"
        return 0
    end

    # Same-length replacement, so perl does what the guide uses bbe for. The
    # pattern only matches an unpatched DLL, so the .bak is always pristine.
    cp -f "$dll" "$dll.bak"
    or return 1
    if not perl -0777 -pe 's/\x12AllowsTransparency/\x09IsEnabled\x1bA\x00\x03AAAAA/g' "$dll.bak" >"$dll"
        cp -f "$dll.bak" "$dll"
        echo "$name: failed to patch $dll" >&2
        return 1
    end
    echo "$name: patched $dll"
end

function _wuwa_launcher_restore --description "Restore patched Kuro launcher DLLs from their .bak backups"
    set -l launcher_dir $argv[1]
    set -l name wuwa_launcher
    test (count $argv) -ge 2; and set name $argv[2]

    set -l version_dir (_wuwa_launcher_version_dir "$launcher_dir" "$name")
    or return 1

    set -l restored 0
    for dll_name in launcher_main.dll launcher_updater.dll
        set -l dll "$version_dir/$dll_name"
        if test -f "$dll.bak"
            mv -f "$dll.bak" "$dll"
            or return 1
            echo "$name: restored $dll"
            set restored 1
        end
    end
    if test $restored -eq 0
        echo "$name: no backup to restore in: $version_dir" >&2
        return 1
    end
end

function _wuwa_launcher_fix --description "Apply game link, WebView2 runtime, WPF, and launcher DLL workarounds"
    argparse 'name=' 'prefix=' 'launcher-dir=' 'proton=' 'allow-missing-game' -- $argv
    or return 1

    set -l name wuwa_launcher
    test -n "$_flag_name"; and set name $_flag_name
    set -l prefix $_flag_prefix

    # Verify launcher files first so missing data fails immediately without
    # initializing an empty Wine prefix or modifying registry entries.
    set -l version_dir (_wuwa_launcher_version_dir "$_flag_launcher_dir" "$name")
    or return 1

    set -l link_args --name "$name" --prefix "$prefix" --launcher-dir "$_flag_launcher_dir"
    set -q _flag_allow_missing_game; and set -a link_args --allow-missing
    _wuwa_link_game $link_args
    or return 1

    set -l proton ""

    set -l key 'Software\\\\Wine\\\\AppDefaults\\\\msedgewebview2.exe'
    if not grep -qF "[$key]" "$prefix/user.reg" 2>/dev/null
        set proton (_game_resolve_proton "$_flag_proton")
        or return 1
        _game_refresh_stale_prefix "$proton" "$prefix"
        env WINEPREFIX=$prefix PROTONPATH=$proton \
            umu-run reg add 'HKCU\Software\Wine\AppDefaults\msedgewebview2.exe' \
            /v Version /d win7 /f
        or begin
            echo "$name: failed to set the WebView2 Windows version" >&2
            return 1
        end
    end

    if not grep -qF '"DisableHWAcceleration"=dword:00000001' "$prefix/user.reg" 2>/dev/null
        if test -z "$proton"
            set proton (_game_resolve_proton "$_flag_proton")
            or return 1
        end
        _game_refresh_stale_prefix "$proton" "$prefix"
        env WINEPREFIX=$prefix PROTONPATH=$proton \
            umu-run reg add 'HKCU\Software\Microsoft\Avalon.Graphics' \
            /v DisableHWAcceleration /t REG_DWORD /d 1 /f
        or begin
            echo "$name: failed to disable WPF hardware acceleration" >&2
            return 1
        end
    end

    _wuwa_ensure_webview "$version_dir" "$name"
    or return 1

    _wuwa_patch_dll "$version_dir/launcher_main.dll" "$name"
    or return 1
    _wuwa_patch_dll "$version_dir/launcher_updater.dll" "$name"
    or return 1
end

function _wuwa_launcher_download --description "Download the latest official Wuthering Waves CN launcher installer"
    set -l dest $argv[1]
    set -l name wuwa_launcher
    test (count $argv) -ge 2; and set name $argv[2]

    set -l meta_url "https://download.kurogames.com/mc_WnGtDn85y8lJB4mTmYHYuNjIl9n6YGVm/official/cn/zh-Hans/pc_app.json"
    set -l json (curl -fsSL "$meta_url")
    or begin
        echo "$name: failed to query official installer metadata from: $meta_url" >&2
        return 1
    end

    set -l installer_version
    set -l urls
    if command -q jq
        set installer_version (printf '%s' "$json" | jq -r '.version // empty')
        set urls (printf '%s' "$json" | jq -r '.primary, .secondary, .third | strings | select(startswith("http"))')
    else
        set -l parsed (printf '%s' "$json" | uv run --no-project python -c '
import json, sys
data = json.load(sys.stdin)
print(data.get("version") or "")
for key in ("primary", "secondary", "third"):
    url = data.get(key)
    if isinstance(url, str) and url.startswith(("https://", "http://")):
        print(url)
')
        or return 1
        set installer_version $parsed[1]
        set urls $parsed[2..]
    end

    if test (count $urls) -eq 0
        echo "$name: no official installer URL found in: $meta_url" >&2
        return 1
    end
    test -n "$installer_version"; and echo "$name: latest official installer version: $installer_version" >&2

    set -l version_args
    test -n "$installer_version"; and set version_args --version "$installer_version"

    for url in $urls
        _game_download_installer --name "$name" --url "$url" --dest "$dest" $version_args
        set -l dl_status $status
        if test $dl_status -eq 0
            return 0
        end
        if test $dl_status -eq 75
            return 1
        end
    end
    return 1
end

# With no action flag this launches the launcher, self-healing game links,
# WebView2 runtime, Wine registry workarounds, and DLL patches before swapping
# the shared WuWa Saved directory. --install, --patch, --restore and --kill
# each do only their own job and are exclusive. --install downloads the latest
# official installer (and caches KRWebViewRuntime) when needed, runs the
# installer in the prefix, then applies all links and fixes automatically on
# exit. --restore undoes the DLL patches; the next launch reapplies them.
function _wuwa_launcher_run --description "Install, patch, restore, launch, or kill a Wuthering Waves launcher prefix"
    set -l name $argv[1]
    set -l prefix $argv[2]
    set -l config_base $argv[3]
    set -e argv[1..3]

    # argparse consumes the flags; keep them for the detached rerun.
    set -l launch_args $argv
    set -l norm_args (_game_normalize_flags $argv | string split0)
    argparse --ignore-unknown --exclusive install,patch,restore,kill \
        'install=?' 'patch' 'restore' 'kill' 'launcher-dir=' 'proton=' 'session-id=' -- $norm_args
    or return 1

    set -l launcher_dir (_wuwa_launcher_dir "$prefix")
    test -n "$_flag_launcher_dir"; and set launcher_dir $_flag_launcher_dir

    # KuroGames Launcher 3.2+ WebView2 133 fails CreateCoreWebView2ControllerAsync
    # (0x80070578 Invalid window handle) under dwproton-11.0-19; default to ge.
    set -l proton ge
    test -n "$_flag_proton"; and set proton $_flag_proton

    if set -q _flag_kill
        _game_kill --name "$name" --prefix "$prefix" --proton "$proton"
        set -l kill_status $status
        _wuwa_cleanup_stale_saved --saved-dir "$HOME/Games/.bin/wuwa/Client/Saved" --config-base "$config_base"
        return $kill_status
    end

    if set -q _flag_restore
        _wuwa_launcher_restore "$launcher_dir" "$name"
        return
    end

    if set -q _flag_patch
        _wuwa_launcher_fix --name "$name" --prefix "$prefix" --launcher-dir "$launcher_dir" --proton "$proton" --allow-missing-game
        return
    end

    _game_resolve_proton "$proton" >/dev/null
    or return 1

    set -l exe "$launcher_dir/launcher.exe"
    set -l cwd_args --cwd "$launcher_dir"
    set -l install_run_args
    set -l saved_dir "$HOME/Games/.bin/wuwa/Client/Saved"
    set -l game_client_dir "$HOME/Games/.bin/wuwa/Client"

    if set -q _flag_install
        set -l cache_home $XDG_CACHE_HOME
        test -n "$cache_home"; or set cache_home $HOME/.cache

        set -l installer $_flag_install

        if test -z "$installer"
            # Keep the installer under $HOME: pressure-vessel isolates /tmp, so
            # umu-run cannot see files downloaded there.
            set installer "$cache_home/games/WutheringWavesLauncher.exe"
            _wuwa_launcher_download "$installer" "$name"
            or return $status
            # Pass the downloaded path to the detached rerun so it does not download again.
            set -l rerun_args
            for arg in $launch_args
                if test "$arg" = --install; or test "$arg" = --install=
                    set -a rerun_args "--install=$installer"
                else
                    set -a rerun_args $arg
                end
            end
            set launch_args $rerun_args
        end

        set exe (path resolve -- "$installer")
        if not test -f "$exe"
            echo "$name: installer not found at: $exe" >&2
            return 1
        end

        # Pre-cache KRWebViewRuntime.zip in the foreground before detaching so
        # post-install provisioning finishes immediately after the installer exits.
        if not contains -- --wait $launch_args
            set -l webview_zip "$cache_home/games/KRWebViewRuntime.zip"
            if not test -s "$webview_zip"
                _wuwa_webview_download "$webview_zip" "$name"
                or return 1
            end
        end

        set cwd_args
        # Installers need no GameMode and can use the host's 64-bit libraries.
        set install_run_args --disable-gamemode --env PROTON_USE_WOW64=1
    else
        # Validate launcher and game data before detaching so a missing install
        # fails synchronously instead of spawning a background process or prefix.
        if not test -f "$exe"
            echo "$name: launcher not found at: $exe (run '$name --install' first)" >&2
            return 1
        end
        _wuwa_launcher_version_dir "$launcher_dir" "$name" >/dev/null
        or return 1
        if not test -d "$game_client_dir"
            echo "$name: game data not found at: $game_client_dir" >&2
            return 1
        end
        set -l saved_lock "$game_client_dir/.wuwa-saved.lock"
        if test -f "$saved_lock"; and not flock -n "$saved_lock" true 2>/dev/null
            echo "$name: shared save directory is in use: $saved_dir (stop the other wuwa launcher first)" >&2
            return 1
        end
    end

    if not contains -- --wait $launch_args
        _game_detach $name $launch_args
        set -l detach_status $status
        if test $detach_status -eq 0; and set -q _flag_install
            echo "$name: close the installer window once installation completes (do not click Launch); post-install link, WebView2, and patches run automatically"
        end
        return $detach_status
    end

    # Named here rather than left in $argv: argparse only keeps an unknown
    # option and its value adjacent by luck, and _game_run would then read the
    # wrong token as the ID.
    set -l session_args
    set -q _flag_session_id; and set session_args --session-id "$_flag_session_id"

    # The launcher UI is a WebView2 page. Under Proton's Wayland driver it
    # loads and runs (its log shows the page and background video playing) but
    # the window stays black, so always use X11.
    set -l run_args --gameid umu-3513350 --disable-wayland
    if test "$name" = wuwa_launcher_daily
        set -a run_args --labwc
    end

    if set -q _flag_install
        _game_run \
            --name "$name" \
            --exe "$exe" \
            --prefix "$prefix" \
            --proton "$proton" \
            $cwd_args \
            $run_args \
            $session_args \
            $install_run_args \
            $argv
        set -l install_status $status
        if test $install_status -ne 0
            return $install_status
        end

        set -l installed_dir $_flag_launcher_dir
        test -z "$installed_dir"; and set installed_dir (_wuwa_launcher_dir "$prefix")
        if not test -f "$installed_dir/launcher.exe"
            echo "$name: installer exited without installing launcher.exe at: $installed_dir" >&2
            return 1
        end

        _wuwa_launcher_fix \
            --name "$name" \
            --prefix "$prefix" \
            --launcher-dir "$installed_dir" \
            --proton "$proton" \
            --allow-missing-game
        return
    end

    _wuwa_launcher_fix --name "$name" --prefix "$prefix" --launcher-dir "$launcher_dir" --proton "$proton"
    or return 1

    _wuwa_with_saved --saved-dir "$saved_dir" --config-base "$config_base" -- \
        _game_run \
        --name "$name" \
        --exe "$exe" \
        --prefix "$prefix" \
        --proton "$proton" \
        $cwd_args \
        $run_args \
        $session_args \
        $argv
end

function wuwa_launcher --description "Install, patch, restore, launch, or kill the official Wuthering Waves launcher"
    _wuwa_launcher_run wuwa_launcher "$HOME/Games/wuwa_launcher" "$HOME/Games/.config/wuwa" $argv
end

function wuwa_launcher_daily --description "Install, patch, restore, launch in labwc, or kill the daily Wuthering Waves launcher"
    _wuwa_launcher_run wuwa_launcher_daily "$HOME/Games/wuwa_launcher_daily" "$HOME/Games/.config/wuwa_daily" $argv
end

# --- Hypergryph Launcher ----------------------------------------------------

function _hypergryph_launcher_download --description "Download the latest official Hypergryph Launcher installer"
    set -l dest $argv[1]
    set -l name hypergryph_launcher
    test (count $argv) -ge 2; and set name $argv[2]

    _game_download_redirect \
        --name "$name" \
        --url "https://launcher.hypergryph.com/launcher/get_latest_launcher?appcode=abYeZZ16BPluCFyT&channel=1&sub_channel=1" \
        --dest "$dest"
end

function _hypergryph_launcher_dir --description "Resolve the Hypergryph Launcher directory in a WINEPREFIX"
    set -l prefix $argv[1]
    if test -f "$prefix/system.reg"
        set -l reg_paths (awk '
            /^\[/ {
                if (in_sec && is_hg && loc != "") print loc
                in_sec = (tolower($0) ~ /microsoft\\\\windows\\\\currentversion\\\\uninstall\\\\/)
                is_hg = 0
                loc = ""
                next
            }
            in_sec {
                if (tolower($0) ~ /hypergryph/) is_hg = 1
                if (/^"(InstallLocation|InstallPath)"=".*"$/) {
                    v = $0
                    sub(/^"[^"]+"="/, "", v)
                    sub(/"$/, "", v)
                    if (v != "") loc = v
                }
            }
            END {
                if (in_sec && is_hg && loc != "") print loc
            }
        ' "$prefix/system.reg")
        for win_path in $reg_paths
            if set -l resolved (_game_win_path_to_unix "$prefix" "$win_path")
                if test -f "$resolved/Launcher.exe"
                    echo "$resolved"
                    return 0
                end
            end
        end
    end

    for candidate in \
        "$prefix/drive_c/Program Files/Hypergryph Launcher" \
        "$prefix/drive_c/Hypergryph Launcher"
        if test -f "$candidate/Launcher.exe"
            echo "$candidate"
            return 0
        end
    end

    echo "$prefix/drive_c/Program Files/Hypergryph Launcher"
end

function _hypergryph_link_games --description "Symlink shared Arknights and Endfield installs into a Hypergryph launcher prefix"
    argparse 'name=' 'launcher-dir=' -- $argv
    or return 1

    set -l name hypergryph_launcher
    test -n "$_flag_name"; and set name $_flag_name
    set -l games_dir "$_flag_launcher_dir/games"

    for game_dir in "Arknights" "Arknights Endfield"
        set -l src "$HOME/Games/.bin/$game_dir"
        if test -d "$src"
            _game_link_dir --name "$name" --src "$src" --dest "$games_dir/$game_dir"
            or return 1
        end
    end
end

# With no action flag this launches the launcher, self-healing game links first.
# --install and --kill each do only their own job and are exclusive. --install
# downloads the latest official installer when no .exe path is given, runs it in
# the prefix, verifies Launcher.exe was installed, and auto-links shared games.
function _hypergryph_launcher_run --description "Install, launch, or kill a Hypergryph launcher prefix"
    set -l name $argv[1]
    set -l prefix $argv[2]
    set -e argv[1..2]

    # argparse consumes the flags; keep them for the detached rerun.
    set -l launch_args $argv
    set -l norm_args (_game_normalize_flags $argv | string split0)
    argparse --ignore-unknown --exclusive install,kill 'install=?' 'kill' 'proton=' 'session-id=' -- $norm_args
    or return 1

    set -l proton ge
    test -n "$_flag_proton"; and set proton $_flag_proton

    if set -q _flag_kill
        _game_kill --name "$name" --prefix "$prefix" --proton "$proton" $argv
        return
    end

    _game_resolve_proton "$proton" >/dev/null
    or return 1

    set -l launcher_dir (_hypergryph_launcher_dir "$prefix")
    set -l exe "$launcher_dir/Launcher.exe"
    set -l cwd_args --cwd "$launcher_dir"
    set -l install_run_args

    if set -q _flag_install
        set -l installer $_flag_install

        if test -z "$installer"
            set -l cache_home $XDG_CACHE_HOME
            test -n "$cache_home"; or set cache_home $HOME/.cache
            # Keep the installer under $HOME: pressure-vessel isolates /tmp, so
            # umu-run cannot see files downloaded there.
            set installer "$cache_home/games/HypergryphLauncher.exe"
            _hypergryph_launcher_download "$installer" "$name"
            or return $status
            # Pass the downloaded path to the detached rerun so it does not download again.
            set -l rerun_args
            for arg in $launch_args
                if test "$arg" = --install; or test "$arg" = --install=
                    set -a rerun_args "--install=$installer"
                else
                    set -a rerun_args $arg
                end
            end
            set launch_args $rerun_args
        end

        set exe (path resolve -- "$installer")
        if not test -f "$exe"
            echo "$name: installer not found at: $exe" >&2
            return 1
        end
        set cwd_args
        # Installers need no GameMode, run better on X11, and can use host 64-bit libraries.
        set install_run_args --disable-gamemode --disable-wayland --env PROTON_USE_WOW64=1
    else
        if not test -f "$exe"
            echo "$name: launcher not found at: $exe (run '$name --install' first)" >&2
            return 1
        end
    end

    if not contains -- --wait $launch_args
        _game_detach $name $launch_args
        set -l detach_status $status
        if test $detach_status -eq 0; and set -q _flag_install
            echo "$name: close the installer window once installation completes; post-install verification and game links run automatically"
        end
        return $detach_status
    end

    set -l session_args
    set -q _flag_session_id; and set session_args --session-id "$_flag_session_id"

    set -l run_args --gameid umu-endfield
    if test "$name" = hypergryph_launcher_daily
        set -a run_args --labwc --disable-wayland
    end

    if set -q _flag_install
        _game_run \
            --name "$name" \
            --exe "$exe" \
            --prefix "$prefix" \
            --proton "$proton" \
            $cwd_args \
            $run_args \
            $session_args \
            $install_run_args \
            $argv
        set -l install_status $status
        if test $install_status -ne 0
            return $install_status
        end

        set -l installed_dir (_hypergryph_launcher_dir "$prefix")
        if not test -f "$installed_dir/Launcher.exe"
            echo "$name: installer exited without installing Launcher.exe at: $installed_dir" >&2
            return 1
        end

        _hypergryph_link_games --name "$name" --launcher-dir "$installed_dir"
        return
    end

    _hypergryph_link_games --name "$name" --launcher-dir "$launcher_dir"
    or return 1

    _game_run \
        --name "$name" \
        --exe "$exe" \
        --prefix "$prefix" \
        --proton "$proton" \
        $cwd_args \
        $run_args \
        $session_args \
        $argv
end

function hypergryph_launcher --description "Install, launch, or kill the Hypergryph launcher"
    _hypergryph_launcher_run hypergryph_launcher "$HOME/Games/arknights-endfield" $argv
end

function hypergryph_launcher_daily --description "Install, launch in labwc, or kill the daily Hypergryph launcher"
    _hypergryph_launcher_run hypergryph_launcher_daily "$HOME/Games/arknights_endfield_daily" $argv
end

# --- Reverse: 1999 ----------------------------------------------------------

function _re1999_download --description "Download the latest official Reverse: 1999 Global PC launcher installer"
    set -l dest $argv[1]
    set -l name re1999
    test (count $argv) -ge 2; and set name $argv[2]

    set -l api_url "https://re1999.bluepoch.com/activity/official/websites/game/query"
    set -l json (curl -fsSL --max-time 10 -X POST "$api_url" \
        -H 'Content-Type: application/json' \
        -d '{"current":1,"pageSize":10,"gameId":60001}')
    or begin
        echo "$name: failed to query official installer metadata from: $api_url" >&2
        return 1
    end

    set -l url ""
    if command -q jq
        set url (printf '%s' "$json" | jq -r '.data.pageData[0].doubleEndUrl // empty')
    else
        set url (printf '%s' "$json" | uv run --no-project python -c '
import json, sys
data = json.load(sys.stdin)
pages = (data.get("data") or {}).get("pageData") or []
print(pages[0].get("doubleEndUrl") or "" if pages else "")
')
        or return 1
    end

    if not string match -qr '^https?://' -- "$url"
        echo "$name: no official installer URL found in: $api_url" >&2
        return 1
    end

    set -l base_url (string replace -r '\?.*$' '' -- "$url")
    set -l installer_version (path basename -- "$base_url")
    set -l version_args
    test -n "$installer_version"; and set version_args --version "$installer_version"

    _game_download_installer --name "$name" --url "$url" --dest "$dest" $version_args
end

function _re1999_launcher_dir --description "Resolve the Reverse: 1999 Global launcher directory in a WINEPREFIX"
    set -l prefix $argv[1]
    if test -f "$prefix/user.reg"
        for win_path in (string match -rgi '^"(?:laucher|launcher)_exe_install_dir"="([^"]+)"$' <"$prefix/user.reg")
            if set -l resolved (_game_win_path_to_unix "$prefix" "$win_path")
                for sub in "$resolved" "$resolved/reverse1999_global"
                    if test -f "$sub/reverse1999-launcher.exe"
                        echo "$sub"
                        return 0
                    end
                end
            end
        end
    end

    if test -f "$prefix/system.reg"
        set -l reg_paths (awk '
            /^\[/ {
                if (in_sec && is_re && loc != "") print loc
                in_sec = (tolower($0) ~ /microsoft\\\\windows\\\\currentversion\\\\uninstall\\\\/)
                is_re = (tolower($0) ~ /reverse1999/)
                loc = ""
                next
            }
            in_sec {
                if (tolower($0) ~ /reverse1999|reverse: 1999/) is_re = 1
                if (/^"(InstallLocation|InstallPath)"=".*"$/) {
                    v = $0
                    sub(/^"[^"]+"="/, "", v)
                    sub(/"$/, "", v)
                    if (v != "") loc = v
                }
            }
            END {
                if (in_sec && is_re && loc != "") print loc
            }
        ' "$prefix/system.reg")
        for win_path in $reg_paths
            if set -l resolved (_game_win_path_to_unix "$prefix" "$win_path")
                for sub in "$resolved" "$resolved/reverse1999_global"
                    if test -f "$sub/reverse1999-launcher.exe"
                        echo "$sub"
                        return 0
                    end
                end
            end
        end
    end

    for candidate in \
        "$prefix/drive_c/Reverse1999/reverse1999_global" \
        "$prefix/drive_c/Reverse1999" \
        "$prefix/drive_c/Program Files/Reverse1999/reverse1999_global"
        if test -f "$candidate/reverse1999-launcher.exe"
            echo "$candidate"
            return 0
        end
    end

    echo "$prefix/drive_c/Reverse1999/reverse1999_global"
end

# NSIS requires its /D destination override to be the final argument.
function re1999 --description "Install, launch, or kill Reverse: 1999 via umu-run"
    # argparse consumes the flags; keep them for the detached rerun.
    set -l launch_args $argv
    set -l norm_args (_game_normalize_flags $argv | string split0)
    argparse --ignore-unknown --exclusive install,kill 'install=?' 'kill' 'proton=' -- $norm_args
    or return 1

    set -l prefix "$HOME/Games/re1999"
    set -l proton $DEFAULT_GAME_PROTON
    test -n "$_flag_proton"; and set proton $_flag_proton

    if set -q _flag_kill
        _game_kill --name re1999 --prefix "$prefix" --proton "$proton" $argv
        return
    end

    _game_resolve_proton "$proton" >/dev/null
    or return 1

    set -l launcher_dir (_re1999_launcher_dir "$prefix")
    set -l exe "$launcher_dir/reverse1999-launcher.exe"
    set -l cwd_args --cwd "$launcher_dir"
    set -l install_args
    set -l install_run_args
    if set -q _flag_install
        set -l installer $_flag_install

        if test -z "$installer"
            set -l cache_home $XDG_CACHE_HOME
            test -n "$cache_home"; or set cache_home $HOME/.cache
            set installer "$cache_home/games/Reverse1999Launcher.exe"
            _re1999_download "$installer" re1999
            or return $status
            set -l rerun_args
            for arg in $launch_args
                if test "$arg" = --install; or test "$arg" = --install=
                    set -a rerun_args "--install=$installer"
                else
                    set -a rerun_args $arg
                end
            end
            set launch_args $rerun_args
        end

        set exe (path resolve -- "$installer")
        if not test -f "$exe"
            echo "re1999: installer not found at: $exe" >&2
            return 1
        end
        set cwd_args
        set install_run_args --disable-gamemode --env PROTON_USE_WOW64=1
        set install_args '/D=C:\Reverse1999'
    else
        if not test -f "$exe"
            echo "re1999: launcher not found at: $exe (run 're1999 --install' first)" >&2
            return 1
        end
    end

    if not contains -- --wait $launch_args
        _game_detach re1999 $launch_args
        set -l detach_status $status
        if test $detach_status -eq 0; and set -q _flag_install
            echo "re1999: close the installer window once installation completes; post-install verification runs automatically"
        end
        return $detach_status
    end

    if set -q _flag_install
        _game_run \
            --name re1999 \
            --exe "$exe" \
            --prefix "$prefix" \
            --proton "$proton" \
            --disable-wayland \
            $cwd_args \
            $install_run_args \
            $argv \
            $install_args
        set -l install_status $status
        if test $install_status -ne 0
            return $install_status
        end

        set -l installed_dir (_re1999_launcher_dir "$prefix")
        if not test -f "$installed_dir/reverse1999-launcher.exe"
            echo "re1999: installer exited without installing reverse199-launcher.exe at: $installed_dir" >&2
            return 1
        end
        return 0
    end

    _game_run \
        --name re1999 \
        --exe "$exe" \
        --prefix "$prefix" \
        --proton "$proton" \
        --disable-wayland \
        $cwd_args \
        $argv
end

# --- Naraka: Bladepoint ------------------------------------------------------

function naraka --description "Launch or stop Naraka: Bladepoint via umu-run"
    set -l launch_args $argv
    set -l norm_args (_game_normalize_flags $argv | string split0)
    argparse --ignore-unknown 'kill' 'proton=' -- $norm_args
    or return 1

    set -l proton $DEFAULT_GAME_PROTON
    test -n "$_flag_proton"; and set proton $_flag_proton
    set -l proton_args
    test -n "$_flag_proton"; and set proton_args --proton "$_flag_proton"

    if set -q _flag_kill
        _game_kill --name naraka --prefix "$HOME/Games/naraka" $proton_args
        return
    end

    _game_resolve_proton "$proton" >/dev/null
    or return 1

    set -l exe "$HOME/Games/.bin/Naraka/LauncherGame.exe"
    if not test -f "$exe"
        echo "naraka: game executable not found at: $exe" >&2
        return 1
    end

    if not contains -- --wait $launch_args
        _game_detach naraka $launch_args
        return
    end

    _game_run \
        --name naraka \
        --exe "$exe" \
        --prefix "$HOME/Games/naraka" \
        --cwd "$HOME/Games/.bin/Naraka" \
        $proton_args \
        $argv
end

function naraka_kill --description "Stop Naraka: Bladepoint by killing its wineserver"
    _game_kill --name naraka --prefix "$HOME/Games/naraka" $argv
end

# --- Alice In Cradle ---------------------------------------------------------

function alice_in_cradle --description "Launch or stop Alice In Cradle via umu-run"
    set -l launch_args $argv
    set -l norm_args (_game_normalize_flags $argv | string split0)
    argparse --ignore-unknown 'kill' 'proton=' -- $norm_args
    or return 1

    set -l proton $DEFAULT_GAME_PROTON
    test -n "$_flag_proton"; and set proton $_flag_proton
    set -l proton_args
    test -n "$_flag_proton"; and set proton_args --proton "$_flag_proton"

    if set -q _flag_kill
        _game_kill --name alice_in_cradle --prefix "$HOME/Games/alice_in_cradle" $proton_args
        return
    end

    _game_resolve_proton "$proton" >/dev/null
    or return 1

    set -l exe "$HOME/Games/.bin/AliceInCradle/AliceInCradle.exe"
    if not test -f "$exe"
        echo "alice_in_cradle: game executable not found at: $exe" >&2
        return 1
    end

    if not contains -- --wait $launch_args
        _game_detach alice_in_cradle $launch_args
        return
    end

    _game_run \
        --name alice_in_cradle \
        --exe "$exe" \
        --prefix "$HOME/Games/alice_in_cradle" \
        --cwd "$HOME/Games/.bin/AliceInCradle" \
        --disable-gamemode \
        $proton_args \
        $argv
end

function alice_in_cradle_kill --description "Stop Alice In Cradle by killing its wineserver"
    _game_kill --name alice_in_cradle --prefix "$HOME/Games/alice_in_cradle" $argv
end

function aic --description "Alias of alice_in_cradle"
    alice_in_cradle $argv
end

function aic_kill --description "Alias of alice_in_cradle_kill"
    alice_in_cradle_kill $argv
end

# --- Symphonic Rain ----------------------------------------------------------

function _symphonic_rain_ensure_setup --description "Ensure Symphonic Rain font and Borland locale registry setup are in place"
    set -l prefix $argv[1]
    set -l game_dir $argv[2]
    set -l proton $argv[3]

    for file in SR_qc.exe SR_qc.MOO sr_loc.dll Essai.ttf
        if not test -f "$game_dir/$file"
            echo "symphonic_rain: required game file not found: $game_dir/$file" >&2
            return 1
        end
    end

    set -l font_dest "$prefix/drive_c/windows/Fonts/Essai.ttf"
    if not test -f "$font_dest"
        mkdir -p "$prefix/drive_c/windows/Fonts"
        or return 1
        cp "$game_dir/Essai.ttf" "$font_dest"
        or return 1
    end

    set -l game_dir_file "$prefix/game-dir"
    set -l recorded_dir ""
    test -f "$game_dir_file"; and set recorded_dir (string trim -- (cat "$game_dir_file"))

    if test "$recorded_dir" != "$game_dir"
        or not grep -qiF '[Software\\\\Borland\\\\Locales]' "$prefix/user.reg" 2>/dev/null
        or not grep -qiF 'SR_qc.exe"="MOO"' "$prefix/user.reg" 2>/dev/null
        # Derive the locale key from Wine's directory rather than assuming a
        # drive letter. The translated executable loads its MOO through it.
        mkdir -p "$prefix/drive_c"
        or return 1
        set -l setup_file "$prefix/drive_c/symphonic-rain-setup.cmd"
        printf '%s\r\n' '@echo off' \
            'reg add "HKEY_CURRENT_USER\Software\Borland\Locales" /v "%cd%\SR_qc.exe" /d MOO /f' > "$setup_file"
        or return 1
        env --chdir="$game_dir" WINEPREFIX="$prefix" PROTONPATH="$proton" PROTON_USE_WOW64=1 \
            umu-run cmd.exe /c 'C:\symphonic-rain-setup.cmd'
        set -l setup_status $status
        rm -f "$setup_file"
        test $setup_status -eq 0; or return $setup_status
        if not grep -qiF '[Software\\\\Borland\\\\Locales]' "$prefix/user.reg" 2>/dev/null
            or not grep -qiF 'SR_qc.exe"="MOO"' "$prefix/user.reg" 2>/dev/null
            echo "symphonic_rain: Borland locale registry key was not written to $prefix/user.reg" >&2
            return 1
        end
    end

    if test "$recorded_dir" != "$game_dir"
        printf '%s\n' "$game_dir" > "$game_dir_file"
        or return 1
    end
end

function symphonic_rain --description "Set up, launch, or stop Symphonic Rain"
    # argparse consumes the flags; keep them for the detached rerun.
    set -l launch_args $argv
    set -l norm_args (_game_normalize_flags $argv | string split0)
    argparse --ignore-unknown --exclusive setup,kill 'setup=?' 'kill' 'proton=' -- $norm_args
    or return 1

    set -l game_dir "$HOME/Games/.bin/Symphonic Rain"
    set -l prefix "$HOME/Games/symphonic_rain"
    set -l game_dir_file "$prefix/game-dir"
    if test -f "$game_dir_file"
        read game_dir < "$game_dir_file"
    end
    set -l proton $DEFAULT_GAME_PROTON
    test -n "$_flag_proton"; and set proton $_flag_proton
    set proton (_game_resolve_proton "$proton")
    or return 1

    if set -q _flag_kill
        _game_kill --name symphonic_rain --prefix "$prefix" --proton "$proton"
        return
    end

    if set -q _flag_setup
        set game_dir "$HOME/Games/.bin/Symphonic Rain"
        if test -n "$_flag_setup"
            set game_dir $_flag_setup
        end
        set game_dir (path resolve -- "$game_dir")
        _symphonic_rain_ensure_setup "$prefix" "$game_dir" "$proton"
        return $status
    end

    for file in SR_qc.exe SR_qc.MOO sr_loc.dll Essai.ttf
        if not test -f "$game_dir/$file"
            echo "symphonic_rain: required game file not found: $game_dir/$file" >&2
            return 1
        end
    end
    if not test -f "$game_dir_file"; and not test -f "$prefix/user.reg"
        echo "symphonic_rain: prefix not set up at: $prefix (run 'symphonic_rain --setup' first)" >&2
        return 1
    end

    if not contains -- --wait $launch_args
        _game_detach symphonic_rain $launch_args
        return
    end

    _symphonic_rain_ensure_setup "$prefix" "$game_dir" "$proton"
    or return 1

    _game_run \
        --name symphonic_rain \
        --exe "$game_dir/SR_qc.exe" \
        --prefix "$prefix" \
        --proton "$proton" \
        --cwd "$game_dir" \
        --disable-wayland \
        --disable-gamemode \
        --env PROTON_USE_WOW64=1 \
        $argv
end

function symphonic_rain_kill --description "Stop Symphonic Rain by killing its wineserver"
    symphonic_rain --kill $argv
end

# --- Silver Palace -----------------------------------------------------------

function _silver_palace_download --description "Download the latest official Silver Palace Global launcher installer"
    set -l dest $argv[1]
    set -l name silver_palace
    test (count $argv) -ge 2; and set name $argv[2]

    _game_download_redirect \
        --name "$name" \
        --url "https://hestore.elementagames.com/api/he/download?appId=sdk_launchen_prod&source=KHNpZ21vYnx8KQ&platform=global_prod" \
        --dest "$dest"
end

function _silver_palace_launcher_dir --description "Resolve the Silver Palace launcher directory in a WINEPREFIX"
    set -l prefix $argv[1]
    if test -f "$prefix/system.reg"
        set -l reg_paths (awk '
            /^\[/ {
                lc = tolower($0)
                in_sec = (lc ~ /silverpalacelauncherglobal\]/ || lc ~ /uninstallsilverpalacelauncher\]/)
                next
            }
            in_sec && /^"(InstallLocation|InstallPath)"=".*"$/ {
                sub(/^"[^"]+"="/, "")
                sub(/"$/, "")
                if ($0 != "") print
            }
        ' "$prefix/system.reg")
        for win_path in $reg_paths
            if set -l resolved (_game_win_path_to_unix "$prefix" "$win_path")
                if test -f "$resolved/Launcher.exe"
                    echo "$resolved"
                    return 0
                end
            end
        end
    end

    for candidate in \
        "$prefix/drive_c/Program Files/SilverPalaceLauncherGlobal" \
        "$prefix/drive_c/Program Files/Silver Palace" \
        "$prefix/drive_c/SilverPalaceLauncherGlobal" \
        "$prefix/drive_c/Silver Palace"
        if test -f "$candidate/Launcher.exe"
            echo "$candidate"
            return 0
        end
    end

    echo "$prefix/drive_c/Program Files/Silver Palace"
end

# Silver Palace's in-game hot-patcher (HeArchive) rejects any symlink / reparse
# point in the game directory path (Error Code: 108). Keep the shared game data
# in ~/Games/.bin/Silver Palace without symlinking it inside drive_c: bind the
# launcher directly to X:\Games\.bin\Silver Palace via Proton's dosdevices/x:
# mapping ($HOME) and remove any legacy drive_c symlink.
function _silver_palace_bind_game --description "Bind Silver Palace launcher configs to X:\\Games\\.bin\\Silver Palace without a drive_c symlink"
    argparse 'prefix=' 'launcher-dir=' -- $argv
    or return 1

    set -l prefix $_flag_prefix
    set -l launcher_dir $_flag_launcher_dir
    set -l legacy_link "$launcher_dir/Silver Palace"
    if test -L "$legacy_link"
        rm -f "$legacy_link"
        echo "silver_palace: removed legacy symlink: $legacy_link" >&2
    end

    set -l src "$HOME/Games/.bin/Silver Palace"
    test -d "$src"; or return 0

    set -l dosdevices "$prefix/dosdevices"
    if test -d "$dosdevices"
        set -l home_real (path resolve -- "$HOME")
        if not test -e "$dosdevices/x:"; or test (path resolve -- "$dosdevices/x:") != "$home_real"
            ln -sfn -- "$home_real" "$dosdevices/x:"
            or return 1
        end
    end

    set -l win_path 'X:\Games\.bin\Silver Palace'
    set -l app_path 'X:/Games/.bin/Silver Palace'
    set -l binding "$prefix/drive_c/users/steamuser/AppData/Roaming/SilverPalaceLauncherGlobal/game_install_binding.conf.dat"
    set -l app_confs (path filter -f "$launcher_dir"/*.*.*.*/app.conf.dat)

    set -l needs_update 0
    if not test -f "$binding"
        or not grep -qF '"SilverPalacerPath":"X:\\\\Games\\\\.bin\\\\Silver Palace"' "$binding" 2>/dev/null
        set needs_update 1
    else
        for conf in $app_confs
            if not grep -qF '"SilverPalacerPath":"X:/Games/.bin/Silver Palace"' "$conf" 2>/dev/null
                set needs_update 1
                break
            end
        end
    end
    test $needs_update -eq 0; and return 0

    uv run --no-project python -c '
import hashlib, json, pathlib, sys

win_path, app_path, binding_arg = sys.argv[1], sys.argv[2], sys.argv[3]
app_confs = [pathlib.Path(p) for p in sys.argv[4:]]

def write_signed(path: pathlib.Path, obj) -> None:
    payload = json.dumps(obj, ensure_ascii=False, separators=(",", ":"))
    digest = hashlib.sha256(payload.encode("utf-8")).hexdigest()
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(f"{payload}\n{digest}", encoding="utf-8")

binding = pathlib.Path(binding_arg)
items = None
if binding.is_file():
    try:
        first = binding.read_text(encoding="utf-8").splitlines()[0]
        parsed = json.loads(first)
        if isinstance(parsed, list) and parsed and isinstance(parsed[0], dict):
            parsed[0]["SilverPalacerPath"] = win_path
            items = parsed
    except Exception:
        items = None
if items is None:
    items = [{"SilverPalacerPath": win_path, "version": 1}]
write_signed(binding, items)

for conf in app_confs:
    try:
        first = conf.read_text(encoding="utf-8").splitlines()[0]
        parsed = json.loads(first)
        if not isinstance(parsed, list):
            continue
    except Exception:
        continue
    updated = False
    for entry in parsed:
        if isinstance(entry, dict) and "SilverPalacerPath" in entry:
            entry["SilverPalacerPath"] = app_path
            updated = True
            break
    if not updated:
        parsed.insert(0, {"SilverPalacerPath": app_path})
    write_signed(conf, parsed)
' "$win_path" "$app_path" "$binding" $app_confs
    or return 1
    echo "silver_palace: bound game path to $win_path" >&2
end

# With no action flag this launches the installed launcher, self-healing the
# game path binding first. --install and --kill each do only their own job and
# are exclusive. --install downloads the latest official installer when no .exe
# path is given, runs it in the prefix, verifies Launcher.exe was installed,
# and binds the shared game directory via X:\Games\.bin\Silver Palace.
function silver_palace --description "Install, launch, or kill Silver Palace via umu-run"
    # argparse consumes the flags; keep them for the detached rerun.
    set -l launch_args $argv
    set -l norm_args (_game_normalize_flags $argv | string split0)
    argparse --ignore-unknown --exclusive install,kill 'install=?' 'kill' 'proton=' 'session-id=' -- $norm_args
    or return 1

    set -l prefix "$HOME/Games/silver_palace"
    set -l proton $DEFAULT_GAME_PROTON
    test -n "$_flag_proton"; and set proton $_flag_proton

    if set -q _flag_kill
        _game_kill --name silver_palace --prefix "$prefix" --proton "$proton" $argv
        return
    end

    _game_resolve_proton "$proton" >/dev/null
    or return 1

    set -l launcher_dir (_silver_palace_launcher_dir "$prefix")
    set -l exe
    set -l cwd_args
    set -l install_run_args

    if set -q _flag_install
        set -l installer $_flag_install

        if test -z "$installer"
            set -l cache_home $XDG_CACHE_HOME
            test -n "$cache_home"; or set cache_home $HOME/.cache
            # Keep the installer under $HOME: pressure-vessel isolates /tmp, so
            # umu-run cannot see files downloaded there.
            set installer "$cache_home/games/SilverPalaceLauncher.exe"
            _silver_palace_download "$installer" silver_palace
            or return $status
            # Pass the downloaded path to the detached rerun so it does not download again.
            set -l rerun_args
            for arg in $launch_args
                if test "$arg" = --install; or test "$arg" = --install=
                    set -a rerun_args "--install=$installer"
                else
                    set -a rerun_args $arg
                end
            end
            set launch_args $rerun_args
        end

        set exe (path resolve -- "$installer")
        if not test -f "$exe"
            echo "silver_palace: installer not found at: $exe" >&2
            return 1
        end
        # Installers need no GameMode, run better on X11, and can use host 64-bit libraries.
        set install_run_args --disable-gamemode --disable-wayland --env PROTON_USE_WOW64=1
    else
        set exe "$launcher_dir/Launcher.exe"
        if not test -f "$exe"
            echo "silver_palace: launcher not found at: $exe (run 'silver_palace --install' first)" >&2
            return 1
        end
        set cwd_args --cwd "$launcher_dir"
    end

    if not contains -- --wait $launch_args
        _game_detach silver_palace $launch_args
        set -l detach_status $status
        if test $detach_status -eq 0; and set -q _flag_install
            echo "silver_palace: close the installer window once installation completes; post-install verification and game path binding run automatically"
        end
        return $detach_status
    end

    set -l session_args
    set -q _flag_session_id; and set session_args --session-id "$_flag_session_id"

    if set -q _flag_install
        _game_run \
            --name silver_palace \
            --exe "$exe" \
            --prefix "$prefix" \
            --proton "$proton" \
            $cwd_args \
            $session_args \
            $install_run_args \
            $argv
        set -l install_status $status
        if test $install_status -ne 0
            return $install_status
        end

        set -l installed_dir (_silver_palace_launcher_dir "$prefix")
        if not test -f "$installed_dir/Launcher.exe"
            echo "silver_palace: installer exited without installing Launcher.exe at: $installed_dir" >&2
            return 1
        end

        _silver_palace_bind_game --prefix "$prefix" --launcher-dir "$installed_dir"
        return
    end

    _silver_palace_bind_game --prefix "$prefix" --launcher-dir "$launcher_dir"
    or return 1

    _game_run \
        --name silver_palace \
        --exe "$exe" \
        --prefix "$prefix" \
        --proton "$proton" \
        $cwd_args \
        $session_args \
        $argv
end
