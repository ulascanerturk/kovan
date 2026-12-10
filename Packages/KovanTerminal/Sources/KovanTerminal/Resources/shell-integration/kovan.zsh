# Kovan shell integration for zsh.
#
# Sourced by Kovan's ZDOTDIR stub `.zshrc` after the user's own configuration. It reports, with escape
# sequences that terminals other than Kovan ignore:
#   OSC 7    the working directory (file://<host><percent-encoded path>) at every prompt
#   OSC 133  A prompt start, B prompt end / command start, C command executed, D;<status> command finished
#   OSC 2    a title suggestion: the directory at the prompt, the command while it runs
#
# Inert unless TERM_PROGRAM=Kovan and KOVAN_SHELL_INTEGRATION is not 0. Safe to source twice.

[[ -o interactive ]] || return 0
emulate -L zsh
[[ $TERM_PROGRAM == Kovan && ${KOVAN_SHELL_INTEGRATION:-1} != 0 ]] || return 0
[[ -t 1 ]] || return 0
(( ${+__kovan_integration_loaded} )) && return 0
typeset -g __kovan_integration_loaded=1
typeset -g __kovan_status=0
typeset -g __kovan_command_ran=0

# Percent-encodes a path byte by byte (everything except unreserved characters and `/`).
__kovan_urlencode() {
    emulate -L zsh
    local LC_ALL=C
    local input=$1 output= char hex
    integer index
    if [[ $input != *[^a-zA-Z0-9/._~-]* ]]; then
        REPLY=$input
        return 0
    fi
    for (( index = 1; index <= ${#input}; index++ )); do
        char=${input[index]}
        if [[ $char == [a-zA-Z0-9/._~-] ]]; then
            output+=$char
        else
            builtin printf -v hex '%%%02X' "'$char"
            output+=$hex
        fi
    done
    REPLY=$output
}

# Control characters are removed so a command line can never smuggle an escape sequence into the title.
__kovan_title() {
    emulate -L zsh
    local text=${1//[[:cntrl:]]/ }
    builtin printf '\e]2;%s\a' "${text[1,200]}"
}

# First precmd hook: keeps the exit status of the command that just finished and reports it.
__kovan_precmd_first() {
    __kovan_status=$?
    if (( __kovan_command_ran )); then
        __kovan_command_ran=0
        builtin printf '\e]133;D;%d\a' "$__kovan_status"
    fi
    return $__kovan_status
}

# Last precmd hook: reports the directory, starts the prompt and ends it. It runs after every other hook so a
# prompt theme that rewrites PS1 cannot drop the end mark, and it returns the original status so `%?` in the
# user's prompt still shows the command's result.
__kovan_precmd_last() {
    emulate -L zsh
    __kovan_urlencode "$PWD"
    builtin printf '\e]7;file://%s%s\a' "${HOST:-localhost}" "$REPLY"
    __kovan_title "${PWD/#$HOME/~}"
    builtin printf '\e]133;A\a'
    if [[ $PS1 != *$'\e]133;B'* ]]; then
        PS1+=$'%{\e]133;B\a%}'
    fi
    # Stay last even if another hook was appended since the previous prompt.
    precmd_functions=(${precmd_functions:#__kovan_precmd_last} __kovan_precmd_last)
    return $__kovan_status
}

__kovan_preexec() {
    __kovan_command_ran=1
    __kovan_title "$1"
    builtin printf '\e]133;C\a'
}

precmd_functions=(__kovan_precmd_first ${precmd_functions:#__kovan_precmd_(first|last)} __kovan_precmd_last)
preexec_functions=(${preexec_functions:#__kovan_preexec} __kovan_preexec)
