# Kovan shell integration for fish.
#
# Installed as vendor_conf.d/kovan.fish in a directory Kovan puts first on XDG_DATA_DIRS, so fish loads it
# before the user's config.fish without any user file being touched. It reports, with escape sequences that
# terminals other than Kovan ignore:
#   OSC 7    the working directory (file://<host><percent-encoded path>) at every prompt
#   OSC 133  A prompt start, B prompt end / command start, C command executed, D;<status> command finished
#   OSC 2    a title suggestion: the directory at the prompt, the command while it runs
#
# Inert unless TERM_PROGRAM=Kovan and KOVAN_SHELL_INTEGRATION is not 0. Safe to load twice.

if status is-interactive; and test "$TERM_PROGRAM" = Kovan; and test "$KOVAN_SHELL_INTEGRATION" != 0; and not set -q __kovan_integration_loaded
    set -g __kovan_integration_loaded 1
    set -g __kovan_command_ran 0

    # Kovan's directory was only needed to get this file loaded: do not hand it on to child processes.
    if set -q XDG_DATA_DIRS
        set -l kept
        for entry in (string split : -- $XDG_DATA_DIRS)
            if not string match -q -r '/shell-integration/xdg$' -- $entry
                set -a kept $entry
            end
        end
        if test (count $kept) -gt 0
            set -gx XDG_DATA_DIRS (string join : -- $kept)
        else
            set -e XDG_DATA_DIRS
        end
    end

    # Control characters are removed so a command line can never smuggle an escape sequence into the title.
    function __kovan_title
        set -l text (string replace -r -a '[[:cntrl:]]' ' ' -- $argv[1] | string sub -l 200)
        printf '\e]2;%s\a' $text
    end

    function __kovan_command_start --on-event fish_preexec
        set -g __kovan_command_ran 1
        __kovan_title "$argv[1]"
        printf '\e]133;C\a'
    end

    function __kovan_command_end --on-event fish_postexec
        set -l last_status $status
        if test "$__kovan_command_ran" = 1
            set -g __kovan_command_ran 0
            printf '\e]133;D;%d\a' $last_status
        end
    end

    # Runs before every prompt is drawn.
    function __kovan_prompt --on-event fish_prompt
        set -l encoded (string escape --style=url -- $PWD | string replace -a %2F /)
        printf '\e]7;file://%s%s\a' $hostname $encoded
        set -l shown $PWD
        if test -n "$HOME"
            if test "$PWD" = "$HOME"
                set shown '~'
            else if string match -q -- "$HOME/*" "$PWD"
                set shown '~'(string sub -s (math (string length -- "$HOME") + 1) -- "$PWD")
            end
        end
        __kovan_title "$shown"
        printf '\e]133;A\a'

        # Wrap the prompt (once, and again if the user redefines it) so the end mark follows its output.
        if not functions fish_prompt | string match -q '*__kovan_user_fish_prompt*'
            functions -e __kovan_user_fish_prompt
            functions -c fish_prompt __kovan_user_fish_prompt
            function fish_prompt
                __kovan_user_fish_prompt $argv
                printf '\e]133;B\a'
            end
        end
    end
end
