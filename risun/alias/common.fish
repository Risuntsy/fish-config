function cat
    bat $argv
end

# function ls
#     eza --color=always $argv
# end

function real_ls
    command ls $argv
end

function real_cat
    command cat $argv
end


function mpv
    if command --query mpv
        command mpv $argv --really-quiet --no-terminal --hwdec=auto
    else
        echo "mpv not found, do nothing"
        return 1
    end
end


function mpv_top
    if command --query mpv
        command mpv $argv --really-quiet --no-terminal --ontop --hwdec=auto
    else
        echo "mpv not found, do nothing"
        return 1
    end
end


function rm
    set -l force 0
    set -l verbose 0
    set -l end_of_options 0
    set -l operands

    for arg in $argv
        if test $end_of_options -eq 1
            set -a operands $arg
            continue
        end

        switch $arg
            case '--'
                set end_of_options 1
            case '--force'
                set force 1
            case '--verbose'
                set verbose 1
            case '--recursive' '--dir'
                # skip these options
            case '-*'
                if string match -qr '^-[rRfdv]+$' -- $arg
                    if string match -q '*f*' -- $arg
                        set force 1
                    end
                    if string match -q '*v*' -- $arg
                        set verbose 1
                    end
                else
                    set -a operands $arg
                end
            case '*'
                set -a operands $arg
        end
    end

    if test (count $operands) -eq 0
        if test $force -eq 1
            return 0
        end
        echo "rm: missing operand" >&2
        return 1
    end

    set -l existing_targets
    set -l missing_targets
    for target in $operands
        if test -e "$target"; or test -L "$target"
            set -a existing_targets $target
        else
            set -a missing_targets $target
        end
    end

    set -l exit_status 0
    if test $force -eq 0
        for target in $missing_targets
            echo "rm: cannot remove '$target': No such file or directory" >&2
            set exit_status 1
        end
    end

    if test (count $existing_targets) -eq 0
        return $exit_status
    end

    if command --query trash
        set -l trash_opts
        if test $verbose -eq 1
            set -a trash_opts -v
        end
        command trash $trash_opts -- $existing_targets; or set exit_status $status
    else
        echo "trash not found, do nothing" >&2
        return 1
    end

    return $exit_status
end

