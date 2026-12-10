# Kovan shell integration for bash (3.2 and later).
#
# Sourced by Kovan's --rcfile after the user's own startup files. It reports, with escape sequences that
# terminals other than Kovan ignore:
#   OSC 7    the working directory (file://<host><percent-encoded path>) at every prompt
#   OSC 133  A prompt start, B prompt end / command start, C command executed, D;<status> command finished
#   OSC 2    a title suggestion: the directory at the prompt, the command while it runs
#
# How it hooks bash: PROMPT_COMMAND (a string or, in bash 5.1+, an array) gets one function in front, which
# keeps `$?`, and one behind, which writes the marks and gives `$?` back; a DEBUG trap marks the start of a
# command and chains whatever trap the user already had. The DEBUG trap is used instead of PS0 because it works
# in the bash 3.2 that macOS ships and gives the exact command text, and the chaining keeps bash-preexec style
# setups working.
#
# Inert unless TERM_PROGRAM=Kovan and KOVAN_SHELL_INTEGRATION is not 0. Safe to source twice.

[[ $- == *i* ]] || return 0
[[ ${TERM_PROGRAM-} == Kovan && ${KOVAN_SHELL_INTEGRATION:-1} != 0 ]] || return 0
[[ -t 1 ]] || return 0
[[ -n ${__kovan_integration_loaded-} ]] && return 0
__kovan_integration_loaded=1
__kovan_status=0
__kovan_command_ran=0
__kovan_ready=0
__kovan_encoded=

# Percent-encodes a path byte by byte (everything except unreserved characters and `/`) into __kovan_encoded.
__kovan_urlencode() {
    local LC_ALL=C input=$1 output= char code hex index
    for ((index = 0; index < ${#input}; index++)); do
        char=${input:index:1}
        case $char in
            [a-zA-Z0-9/._~-]) output+=$char ;;
            *)
                # Old bash sign-extends bytes above 0x7f; keep only the low byte.
                printf -v code '%d' "'$char"
                printf -v hex '%%%02X' $((code & 255))
                output+=$hex
                ;;
        esac
    done
    __kovan_encoded=$output
}

# Control characters are removed so a command line can never smuggle an escape sequence into the title.
__kovan_title() {
    local text=${1//[[:cntrl:]]/ }
    printf '\033]2;%s\007' "${text:0:200}"
}

# First prompt hook: keeps the exit status of the command that just finished and reports it.
__kovan_precmd_first() {
    __kovan_status=$?
    __kovan_ready=0
    if [[ $__kovan_command_ran == 1 ]]; then
        __kovan_command_ran=0
        printf '\033]133;D;%d\007' "$__kovan_status"
    fi
    return "$__kovan_status"
}

# Last prompt hook: reports the directory, starts the prompt and ends it. It runs after every other hook so a
# prompt theme that rewrites PS1 cannot drop the end mark, and it returns the original status so a prompt that
# shows `$?` still sees the command's result.
__kovan_precmd_last() {
    local shown=$PWD tilde='~'
    __kovan_urlencode "$PWD"
    printf '\033]7;file://%s%s\007' "${HOSTNAME:-localhost}" "$__kovan_encoded"
    if [[ -n $HOME ]]; then
        shown=${PWD/#"$HOME"/$tilde}
    fi
    __kovan_title "$shown"
    printf '\033]133;A\007'
    if [[ $PS1 != *'133;B'* ]]; then
        PS1=$PS1'\[\033]133;B\007\]'
    fi
    __kovan_ready=1
    return "$__kovan_status"
}

# DEBUG trap body: the first command after a prompt is the one the user typed. $1 is `$?`, $2 the command.
__kovan_debug() {
    local status=$1
    if [[ $__kovan_ready == 1 && $2 != __kovan_precmd_first* ]]; then
        __kovan_ready=0
        __kovan_command_ran=1
        __kovan_title "$2"
        printf '\033]133;C\007'
    fi
    return "$status"
}

# bash drops a DEBUG trap that a sourced file or a function sets when the user already had one, so the trap is
# installed by the first prompt, from PROMPT_COMMAND at the top level, with `eval`. The user's trap is kept and
# runs after ours.
__kovan_previous_trap=
__kovan_trap_output=$(trap -p DEBUG)
if [[ -n $__kovan_trap_output ]]; then
    eval "__kovan_trap_words=($__kovan_trap_output)"
    __kovan_previous_trap=${__kovan_trap_words[2]-}
fi
__kovan_trap_command='__kovan_debug "$?" "$BASH_COMMAND"'${__kovan_previous_trap:+;$__kovan_previous_trap}
__kovan_install='trap "$__kovan_trap_command" DEBUG; __kovan_install=:'
unset __kovan_trap_output __kovan_trap_words __kovan_previous_trap

# `eval` and the install step reset `$?`; this gives it back.
__kovan_restore_status() {
    return "$__kovan_status"
}

# Newlines, not semicolons, join the pieces: a user value that ends in `;` or `&` stays valid.
if [[ "$(declare -p PROMPT_COMMAND 2>/dev/null)" == "declare -a"* ]]; then
    PROMPT_COMMAND=(
        __kovan_precmd_first 'eval "$__kovan_install"' __kovan_restore_status
        "${PROMPT_COMMAND[@]}" __kovan_precmd_last
    )
else
    __kovan_user_prompt_command=${PROMPT_COMMAND-}
    PROMPT_COMMAND=$'__kovan_precmd_first\neval "$__kovan_install"\n__kovan_restore_status\n'
    PROMPT_COMMAND+="$__kovan_user_prompt_command"$'\n__kovan_precmd_last'
    unset __kovan_user_prompt_command
fi
